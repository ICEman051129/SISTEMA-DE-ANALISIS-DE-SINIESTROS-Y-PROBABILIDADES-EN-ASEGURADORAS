USE seguros_db;

/* ---------------------------------------------------------------------
   SECCIÓN 5: FUNCIONES, PROCEDIMIENTOS Y DISPARADORES
   Convención de errores: cada procedimiento abre una transacción,
   valida reglas de negocio con SIGNAL y, ante cualquier excepción,
   un EXIT HANDLER lee el mensaje (GET DIAGNOSTICS), hace ROLLBACK y
   devuelve 'ERROR: ...' en la columna Resultado.
   --------------------------------------------------------------------- */
DELIMITER //

-- 5.1 FUNCIONES ACTUARIALES -------------------------------------------------
CREATE FUNCTION fn_edad(p_fecha_nac DATE, p_fecha_ref DATE)
RETURNS INT
DETERMINISTIC
BEGIN
  RETURN TIMESTAMPDIFF(YEAR, p_fecha_nac, p_fecha_ref);
END //

CREATE FUNCTION fn_qx(p_edad INT, p_sexo CHAR(1))
RETURNS DECIMAL(10,8)
READS SQL DATA
BEGIN
  DECLARE v_qx DECIMAL(10,8) DEFAULT NULL;
  SELECT qx INTO v_qx FROM tabla_mortalidad WHERE edad = p_edad AND sexo = p_sexo;
  IF v_qx IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Edad fuera de la tabla de mortalidad (18 a 100 años)';
  END IF;
  RETURN v_qx;
END //

-- Prima de riesgo de un seguro de vida temporal a 1 año: S * qx * (1 + recargo)
CREATE FUNCTION fn_prima_riesgo_vida(p_edad INT, p_sexo CHAR(1), p_suma DECIMAL(14,2), p_recargo DECIMAL(5,4))
RETURNS DECIMAL(12,2)
READS SQL DATA
BEGIN
  RETURN ROUND(p_suma * fn_qx(p_edad, p_sexo) * (1 + p_recargo), 2);
END //

-- 5.2 PROCEDIMIENTO 1: emitir póliza (tarificación + alta) ---------------------
CREATE PROCEDURE sp_emitir_poliza(
  IN  p_cliente_id      INT UNSIGNED,
  IN  p_producto_id     SMALLINT UNSIGNED,
  IN  p_agente_id       SMALLINT UNSIGNED,
  IN  p_fecha_inicio    DATE,
  IN  p_suma_asegurada  DECIMAL(14,2),
  OUT p_poliza_id       INT UNSIGNED
)
BEGIN
  DECLARE v_msg VARCHAR(255) DEFAULT NULL;
  DECLARE v_sexo CHAR(1) DEFAULT NULL;
  DECLARE v_fecha_nac DATE;
  DECLARE v_agente_activo BOOLEAN DEFAULT NULL;
  DECLARE v_ramo VARCHAR(30) DEFAULT NULL;
  DECLARE v_prima_base DECIMAL(12,2);
  DECLARE v_tasa DECIMAL(8,6);
  DECLARE v_suma_max DECIMAL(14,2);
  DECLARE v_prod_activo BOOLEAN;
  DECLARE v_prima DECIMAL(12,2);

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;   -- primero leer el error
    ROLLBACK;                                           -- después revertir
    SET p_poliza_id = NULL;
    SELECT CONCAT('ERROR: ', v_msg) AS Resultado;
  END;

  START TRANSACTION;

  SELECT sexo, fecha_nacimiento INTO v_sexo, v_fecha_nac FROM clientes WHERE cliente_id = p_cliente_id;
  IF v_sexo IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El cliente no existe';
  END IF;

  SELECT activo INTO v_agente_activo FROM agentes WHERE agente_id = p_agente_id;
  IF v_agente_activo IS NULL OR v_agente_activo = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El agente no existe o está inactivo';
  END IF;

  SELECT pr.prima_base, pr.tasa_prima, pr.suma_asegurada_max, pr.activo, r.nombre
    INTO v_prima_base, v_tasa, v_suma_max, v_prod_activo, v_ramo
  FROM productos pr JOIN ramos r ON r.ramo_id = pr.ramo_id
  WHERE pr.producto_id = p_producto_id;
  IF v_ramo IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El producto no existe';
  END IF;
  IF v_prod_activo = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El producto está inactivo';
  END IF;
  IF p_suma_asegurada <= 0 OR p_suma_asegurada > v_suma_max THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La suma asegurada es inválida o excede el máximo del producto';
  END IF;

  -- Tarificación: vida usa la probabilidad de fallecimiento qx; los demás ramos, tasa sobre suma asegurada
  IF v_ramo = 'VIDA' THEN
    SET v_prima = v_prima_base + fn_prima_riesgo_vida(fn_edad(v_fecha_nac, p_fecha_inicio), v_sexo, p_suma_asegurada, 0.3000);
  ELSE
    SET v_prima = ROUND(v_prima_base + p_suma_asegurada * v_tasa, 2);
  END IF;

  INSERT INTO polizas (numero_poliza, cliente_id, producto_id, agente_id, fecha_inicio, fecha_fin,
                       suma_asegurada, prima_anual, estatus)
  VALUES (LEFT(UUID(), 20), p_cliente_id, p_producto_id, p_agente_id, p_fecha_inicio,
          DATE_SUB(DATE_ADD(p_fecha_inicio, INTERVAL 12 MONTH), INTERVAL 1 DAY),
          p_suma_asegurada, v_prima, 'VIGENTE');
  SET p_poliza_id = LAST_INSERT_ID();

  UPDATE polizas
     SET numero_poliza = CONCAT('POL-', YEAR(p_fecha_inicio), '-', LPAD(p_poliza_id, 5, '0'))
   WHERE poliza_id = p_poliza_id;

  COMMIT;
  SELECT CONCAT('OK: póliza ', p_poliza_id, ' emitida con prima anual de $', v_prima) AS Resultado;
END //

-- 5.3 PROCEDIMIENTO 2: registrar siniestro (validaciones + asignación de ajustador)
CREATE PROCEDURE sp_registrar_siniestro(
  IN  p_poliza_id         INT UNSIGNED,
  IN  p_tipo_id           TINYINT UNSIGNED,
  IN  p_fecha_ocurrencia  DATE,
  IN  p_fecha_reporte     DATE,
  IN  p_monto_reclamado   DECIMAL(14,2),
  IN  p_descripcion       VARCHAR(200),
  OUT p_siniestro_id      INT UNSIGNED
)
BEGIN
  DECLARE v_msg VARCHAR(255) DEFAULT NULL;
  DECLARE v_ramo_poliza TINYINT UNSIGNED DEFAULT NULL;
  DECLARE v_ramo_tipo   TINYINT UNSIGNED DEFAULT NULL;
  DECLARE v_suma DECIMAL(14,2);
  DECLARE v_ajustador SMALLINT UNSIGNED DEFAULT NULL;

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
    ROLLBACK;
    SET p_siniestro_id = NULL;
    SELECT CONCAT('ERROR: ', v_msg) AS Resultado;
  END;

  START TRANSACTION;

  SELECT pr.ramo_id, po.suma_asegurada INTO v_ramo_poliza, v_suma
  FROM polizas po JOIN productos pr ON pr.producto_id = po.producto_id
  WHERE po.poliza_id = p_poliza_id;
  IF v_ramo_poliza IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La póliza no existe';
  END IF;

  SELECT ramo_id INTO v_ramo_tipo FROM tipos_siniestro WHERE tipo_id = p_tipo_id;
  IF v_ramo_tipo IS NULL OR v_ramo_tipo <> v_ramo_poliza THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El tipo de siniestro no corresponde al ramo de la póliza';
  END IF;

  IF p_monto_reclamado > v_suma THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El monto reclamado excede la suma asegurada';
  END IF;

  -- Se asigna el ajustador activo del ramo con menos casos abiertos (balanceo de carga)
  SELECT a.ajustador_id INTO v_ajustador
  FROM ajustadores a
  LEFT JOIN siniestros s ON s.ajustador_id = a.ajustador_id
                        AND s.estatus IN ('REPORTADO', 'EN_REVISION', 'APROBADO')
  WHERE a.ramo_id = v_ramo_poliza AND a.activo = TRUE
  GROUP BY a.ajustador_id
  ORDER BY COUNT(s.siniestro_id), a.ajustador_id
  LIMIT 1;
  IF v_ajustador IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No hay ajustadores activos para el ramo';
  END IF;

  -- La vigencia de la póliza la valida el trigger trg_siniestros_bi
  INSERT INTO siniestros (poliza_id, tipo_id, ajustador_id, fecha_ocurrencia, fecha_reporte,
                          monto_reclamado, estatus, descripcion)
  VALUES (p_poliza_id, p_tipo_id, v_ajustador, p_fecha_ocurrencia, p_fecha_reporte,
          p_monto_reclamado, 'EN_REVISION', p_descripcion);
  SET p_siniestro_id = LAST_INSERT_ID();

  COMMIT;
  SELECT CONCAT('OK: siniestro ', p_siniestro_id, ' registrado y asignado al ajustador ', v_ajustador) AS Resultado;
END //

-- 5.4 PROCEDIMIENTO 3: resolver siniestro (aprobar o rechazar) ------------------
CREATE PROCEDURE sp_resolver_siniestro(
  IN p_siniestro_id    INT UNSIGNED,
  IN p_decision        VARCHAR(10),          -- 'APROBAR' o 'RECHAZAR'
  IN p_monto_aprobado  DECIMAL(14,2)
)
BEGIN
  DECLARE v_msg VARCHAR(255) DEFAULT NULL;
  DECLARE v_estatus VARCHAR(12) DEFAULT NULL;
  DECLARE v_reclamado DECIMAL(14,2);

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
    ROLLBACK;
    SELECT CONCAT('ERROR: ', v_msg) AS Resultado;
  END;

  START TRANSACTION;

  SELECT estatus, monto_reclamado INTO v_estatus, v_reclamado
  FROM siniestros WHERE siniestro_id = p_siniestro_id FOR UPDATE;   -- bloquea la fila

  IF v_estatus IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El siniestro no existe';
  END IF;
  IF v_estatus NOT IN ('REPORTADO', 'EN_REVISION') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo se resuelven siniestros REPORTADOS o EN_REVISION';
  END IF;

  IF p_decision = 'APROBAR' THEN
    IF p_monto_aprobado IS NULL OR p_monto_aprobado <= 0 OR p_monto_aprobado > v_reclamado THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El monto aprobado debe ser mayor a 0 y no exceder lo reclamado';
    END IF;
    UPDATE siniestros SET estatus = 'APROBADO', monto_aprobado = p_monto_aprobado
     WHERE siniestro_id = p_siniestro_id;
  ELSEIF p_decision = 'RECHAZAR' THEN
    UPDATE siniestros SET estatus = 'RECHAZADO', monto_aprobado = NULL
     WHERE siniestro_id = p_siniestro_id;
  ELSE
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Decisión inválida: use APROBAR o RECHAZAR';
  END IF;

  COMMIT;
  SELECT CONCAT('OK: siniestro ', p_siniestro_id, ' resuelto como ', p_decision) AS Resultado;
END //

-- 5.5 PROCEDIMIENTO 4: pagar siniestro (pagos parciales o totales) --------------
CREATE PROCEDURE sp_pagar_siniestro(
  IN p_siniestro_id  INT UNSIGNED,
  IN p_monto         DECIMAL(14,2),
  IN p_fecha_pago    DATE,
  IN p_beneficiario  VARCHAR(100)
)
BEGIN
  DECLARE v_msg VARCHAR(255) DEFAULT NULL;
  DECLARE v_estatus VARCHAR(12) DEFAULT NULL;
  DECLARE v_aprobado DECIMAL(14,2);
  DECLARE v_pagado DECIMAL(14,2) DEFAULT 0;

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
    ROLLBACK;
    SELECT CONCAT('ERROR: ', v_msg) AS Resultado;
  END;

  START TRANSACTION;

  SELECT estatus, monto_aprobado INTO v_estatus, v_aprobado
  FROM siniestros WHERE siniestro_id = p_siniestro_id FOR UPDATE;

  IF v_estatus IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El siniestro no existe';
  END IF;
  IF v_estatus <> 'APROBADO' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo se pagan siniestros en estatus APROBADO';
  END IF;

  SELECT IFNULL(SUM(monto), 0) INTO v_pagado FROM pagos_siniestros WHERE siniestro_id = p_siniestro_id;
  IF v_pagado + p_monto > v_aprobado THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El pago excede el saldo pendiente del monto aprobado';
  END IF;

  INSERT INTO pagos_siniestros (siniestro_id, fecha_pago, monto, beneficiario)
  VALUES (p_siniestro_id, p_fecha_pago, p_monto, p_beneficiario);

  IF v_pagado + p_monto = v_aprobado THEN
    UPDATE siniestros SET estatus = 'PAGADO' WHERE siniestro_id = p_siniestro_id;
  END IF;

  COMMIT;
  SELECT CONCAT('OK: pago de $', p_monto, ' registrado. Saldo pendiente: $', v_aprobado - v_pagado - p_monto) AS Resultado;
END //

-- 5.6 PROCEDIMIENTO 5: cancelar póliza (con cálculo de prima no devengada) ------
CREATE PROCEDURE sp_cancelar_poliza(
  IN p_poliza_id          INT UNSIGNED,
  IN p_fecha_cancelacion  DATE
)
BEGIN
  DECLARE v_msg VARCHAR(255) DEFAULT NULL;
  DECLARE v_estatus VARCHAR(12) DEFAULT NULL;
  DECLARE v_inicio DATE;
  DECLARE v_fin DATE;
  DECLARE v_prima DECIMAL(12,2);
  DECLARE v_devolucion DECIMAL(12,2);

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
    ROLLBACK;
    SELECT CONCAT('ERROR: ', v_msg) AS Resultado;
  END;

  START TRANSACTION;

  SELECT estatus, fecha_inicio, fecha_fin, prima_anual INTO v_estatus, v_inicio, v_fin, v_prima
  FROM polizas WHERE poliza_id = p_poliza_id FOR UPDATE;

  IF v_estatus IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La póliza no existe';
  END IF;
  IF v_estatus <> 'VIGENTE' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Solo se pueden cancelar pólizas VIGENTES';
  END IF;
  IF p_fecha_cancelacion <= v_inicio OR p_fecha_cancelacion >= v_fin THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La fecha de cancelación debe estar dentro de la vigencia';
  END IF;
  IF EXISTS (SELECT 1 FROM siniestros WHERE poliza_id = p_poliza_id AND fecha_ocurrencia > p_fecha_cancelacion) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Existen siniestros posteriores a la fecha de cancelación';
  END IF;

  -- Prima no devengada proporcional a los días restantes de vigencia
  SET v_devolucion = ROUND(v_prima * DATEDIFF(v_fin, p_fecha_cancelacion) / (DATEDIFF(v_fin, v_inicio) + 1), 2);

  UPDATE polizas SET estatus = 'CANCELADA', fecha_fin = p_fecha_cancelacion WHERE poliza_id = p_poliza_id;

  COMMIT;
  SELECT CONCAT('OK: póliza ', p_poliza_id, ' cancelada. Prima no devengada: $', v_devolucion) AS Resultado;
END //

-- 5.7 PROCEDIMIENTO 6: actualizar estatus por vencimiento (proceso por lotes) ---
CREATE PROCEDURE sp_actualizar_estatus_polizas(IN p_fecha_corte DATE)
BEGIN
  DECLARE v_msg VARCHAR(255) DEFAULT NULL;
  DECLARE v_actualizadas INT DEFAULT 0;

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
    ROLLBACK;
    SELECT CONCAT('ERROR: ', v_msg) AS Resultado;
  END;

  START TRANSACTION;
  UPDATE polizas SET estatus = 'VENCIDA'
   WHERE estatus = 'VIGENTE' AND fecha_fin < p_fecha_corte;
  SET v_actualizadas = ROW_COUNT();
  COMMIT;
  SELECT CONCAT('OK: ', v_actualizadas, ' pólizas marcadas como VENCIDAS al ', p_fecha_corte) AS Resultado;
END //

-- 5.8 DISPARADORES ---------------------------------------------------------
-- Regla que un CHECK no puede validar (involucra otra tabla): el siniestro debe ocurrir dentro de la vigencia
CREATE TRIGGER trg_siniestros_bi BEFORE INSERT ON siniestros
FOR EACH ROW
BEGIN
  DECLARE v_inicio DATE DEFAULT NULL;
  DECLARE v_fin DATE DEFAULT NULL;
  SELECT fecha_inicio, fecha_fin INTO v_inicio, v_fin FROM polizas WHERE poliza_id = NEW.poliza_id;
  IF v_inicio IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La póliza del siniestro no existe';
  END IF;
  IF NEW.fecha_ocurrencia < v_inicio OR NEW.fecha_ocurrencia > v_fin THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El siniestro ocurrió fuera de la vigencia de la póliza';
  END IF;
END //

-- Segunda barrera de integridad: la suma de pagos nunca puede exceder el monto aprobado
CREATE TRIGGER trg_pagos_siniestros_bi BEFORE INSERT ON pagos_siniestros
FOR EACH ROW
BEGIN
  DECLARE v_aprobado DECIMAL(14,2) DEFAULT NULL;
  DECLARE v_pagado DECIMAL(14,2) DEFAULT 0;
  SELECT monto_aprobado INTO v_aprobado FROM siniestros WHERE siniestro_id = NEW.siniestro_id;
  IF v_aprobado IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'El siniestro no tiene monto aprobado';
  END IF;
  SELECT IFNULL(SUM(monto), 0) INTO v_pagado FROM pagos_siniestros WHERE siniestro_id = NEW.siniestro_id;
  IF v_pagado + NEW.monto > v_aprobado THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'La suma de pagos excede el monto aprobado';
  END IF;
END //

-- Auditoría: alta de siniestro
CREATE TRIGGER trg_siniestros_ai AFTER INSERT ON siniestros
FOR EACH ROW
BEGIN
  INSERT INTO bitacora_siniestros (siniestro_id, estatus_anterior, estatus_nuevo, usuario)
  VALUES (NEW.siniestro_id, NULL, NEW.estatus, USER());
END //

-- Auditoría: cambios de estatus
CREATE TRIGGER trg_siniestros_au AFTER UPDATE ON siniestros
FOR EACH ROW
BEGIN
  IF NOT (OLD.estatus <=> NEW.estatus) THEN
    INSERT INTO bitacora_siniestros (siniestro_id, estatus_anterior, estatus_nuevo, usuario)
    VALUES (NEW.siniestro_id, OLD.estatus, NEW.estatus, USER());
  END IF;
END //

DELIMITER ;
