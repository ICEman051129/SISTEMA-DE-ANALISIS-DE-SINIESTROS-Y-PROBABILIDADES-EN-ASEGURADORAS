USE seguros_db;

/* ---------------------------------------------------------------------
   SECCIÓN 7: PRUEBAS DE TRANSACCIONES Y CONTROL DE ERRORES
   Estas pruebas MODIFICAN datos (por eso van después de las consultas).
   Cliente 10 = Luis Herrera (hombre, 40 años al 2026-11-23); agente 2 activo; agente 8 inactivo.
   --------------------------------------------------------------------- */

-- ===== Bloque A: emisión de pólizas ======================================
SELECT '=== PRUEBA 1: emitir póliza de AUTOS (producto 2, suma $350,000) ===' AS Test;
SET @poliza_auto = NULL;
CALL sp_emitir_poliza(10, 2, 2, '2026-11-23', 350000.00, @poliza_auto);
SELECT poliza_id, numero_poliza, fecha_inicio, fecha_fin, suma_asegurada, prima_anual, estatus
FROM polizas WHERE poliza_id = @poliza_auto;                 -- prima esperada = 4,500 + 350,000 x 0.018 = 10,800.00

SELECT '=== PRUEBA 2: emitir póliza de VIDA (prima con probabilidad qx) ===' AS Test;
SET @poliza_vida = NULL;
CALL sp_emitir_poliza(10, 4, 3, '2026-11-23', 1000000.00, @poliza_vida);
SELECT poliza_id, numero_poliza, suma_asegurada, prima_anual,
       fn_edad('1986-09-15', '2026-11-23') AS edad, fn_qx(40, 'M') AS qx
FROM polizas WHERE poliza_id = @poliza_vida;                 -- prima = 800 + 1,000,000 x qx x 1.30

SELECT '=== PRUEBA 3: errores de validación (deben devolver ERROR y no insertar) ===' AS Test;
CALL sp_emitir_poliza(10, 1, 2, '2026-11-23', 9000000.00, @x);   -- suma mayor al máximo del producto
CALL sp_emitir_poliza(10, 2, 8, '2026-11-23', 300000.00, @x);    -- agente inactivo
CALL sp_emitir_poliza(9999, 2, 2, '2026-11-23', 300000.00, @x);  -- cliente inexistente

-- ===== Bloque B: ciclo de vida de un siniestro =========================
SELECT '=== PRUEBA 4: registrar siniestro válido (asigna ajustador con menor carga) ===' AS Test;
SET @sin_auto = NULL;
CALL sp_registrar_siniestro(@poliza_auto, 1, '2026-11-23', '2026-11-23', 24000.00, 'Colisión en cruce vial', @sin_auto);

SELECT '=== PRUEBA 5: siniestros inválidos (trigger y validaciones) ===' AS Test;
CALL sp_registrar_siniestro(@poliza_auto, 1, '2025-01-10', '2025-01-11', 5000.00, 'Fuera de vigencia', @x);   -- trigger de vigencia
CALL sp_registrar_siniestro(@poliza_auto, 11, '2026-11-23', '2026-11-23', 5000.00, 'Tipo de otro ramo', @x);  -- tipo no corresponde al ramo
CALL sp_registrar_siniestro(@poliza_auto, 1, '2026-11-23', '2026-11-23', 9999999.00, 'Monto excesivo', @x);   -- excede suma asegurada

SELECT '=== PRUEBA 6: aprobar siniestro ===' AS Test;
CALL sp_resolver_siniestro(@sin_auto, 'APROBAR', 21000.00);

SELECT '=== PRUEBA 7: pagos parcial, excedente (error) y liquidación ===' AS Test;
CALL sp_pagar_siniestro(@sin_auto, 10000.00, '2026-11-23', 'Luis Herrera');   -- parcial: sigue APROBADO
CALL sp_pagar_siniestro(@sin_auto, 20000.00, '2026-11-23', 'Luis Herrera');   -- excede el saldo: ROLLBACK
CALL sp_pagar_siniestro(@sin_auto, 11000.00, '2026-11-23', 'Luis Herrera');   -- liquida: pasa a PAGADO

SELECT '=== PRUEBA 8: estado final y bitácora de auditoría (trigger) ===' AS Test;
SELECT siniestro_id, estatus, monto_reclamado, monto_aprobado FROM siniestros WHERE siniestro_id = @sin_auto;
SELECT SUM(monto) AS total_pagado FROM pagos_siniestros WHERE siniestro_id = @sin_auto;
SELECT bitacora_id, siniestro_id, estatus_anterior, estatus_nuevo, usuario, fecha_evento
FROM bitacora_siniestros WHERE siniestro_id = @sin_auto ORDER BY bitacora_id;

-- ===== Bloque C: cancelación y proceso por lotes =======================
SELECT '=== PRUEBA 9: cancelar póliza (prima no devengada) y reintento (error) ===' AS Test;
CALL sp_cancelar_poliza(@poliza_vida, '2026-12-15');
CALL sp_cancelar_poliza(@poliza_vida, '2026-12-20');                          -- ya está CANCELADA: error

SELECT '=== PRUEBA 10: proceso por lotes de vencimientos al 2026-12-31 ===' AS Test;
CALL sp_actualizar_estatus_polizas('2026-12-31');

-- ===== Bloque D: control manual de transacciones =======================
SELECT '=== PRUEBA 11: ROLLBACK TO SAVEPOINT y ROLLBACK total ===' AS Test;
SELECT COUNT(*) AS pagos_prima_antes FROM pagos_prima;
START TRANSACTION;
  INSERT INTO pagos_prima (poliza_id, fecha_pago, monto, metodo) VALUES (@poliza_auto, '2026-11-23', 1000.00, 'TARJETA');
  SAVEPOINT sp_primer_pago;
  INSERT INTO pagos_prima (poliza_id, fecha_pago, monto, metodo) VALUES (@poliza_auto, '2026-11-23', 2000.00, 'EFECTIVO');
  SELECT COUNT(*) AS pagos_prima_en_transaccion FROM pagos_prima;     -- +2
  ROLLBACK TO SAVEPOINT sp_primer_pago;                                -- deshace solo el segundo pago
  SELECT COUNT(*) AS pagos_prima_tras_savepoint FROM pagos_prima;     -- +1
ROLLBACK;                                                              -- deshace todo
SELECT COUNT(*) AS pagos_prima_despues FROM pagos_prima;              -- igual que al inicio

-- ===== Bloque E: pruebas de restricciones (descomente UNA a la vez; cada una debe fallar) =====
-- INSERT INTO pagos_prima (poliza_id, fecha_pago, monto, metodo) VALUES (1, '2026-11-23', -50, 'TARJETA');   -- CHECK monto > 0
-- INSERT INTO clientes (nombre, apellido_paterno, fecha_nacimiento, sexo, email, estado_id)
--   VALUES ('Prueba', 'Duplicado', '1990-01-01', 'M', 'javier.torres1@example.com', 1);                                  -- UNIQUE email
-- INSERT INTO polizas (numero_poliza, cliente_id, producto_id, agente_id, fecha_inicio, fecha_fin, suma_asegurada, prima_anual)
--   VALUES ('POL-X', 1, 1, 1, '2026-01-10', '2026-01-01', 100000, 5000);                                     -- CHECK fecha_fin > fecha_inicio
-- DELETE FROM clientes WHERE cliente_id = 1;                                                                  -- FK RESTRICT (tiene pólizas)
