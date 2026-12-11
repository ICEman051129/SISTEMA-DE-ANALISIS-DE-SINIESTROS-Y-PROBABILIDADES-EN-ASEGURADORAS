USE seguros_db;

/* ---------------------------------------------------------------------
   SECCIÓN 4: OPTIMIZACIÓN (ÍNDICES, VISTAS Y PARTICIONAMIENTO)
   --------------------------------------------------------------------- */

-- 4.1 Índices adicionales (los de llaves compuestas ya se definieron en el CREATE TABLE)
CREATE INDEX idx_polizas_estatus_fin   ON polizas (estatus, fecha_fin);      -- filtros por estatus/vencimiento
CREATE INDEX idx_polizas_vigencia      ON polizas (fecha_inicio, fecha_fin); -- cálculo de exposición por año
CREATE INDEX idx_polizas_producto      ON polizas (producto_id, fecha_inicio);
CREATE INDEX idx_siniestros_fecha      ON siniestros (fecha_ocurrencia);     -- series de tiempo
CREATE INDEX idx_siniestros_estatus    ON siniestros (estatus, fecha_reporte); -- bandeja de pendientes
CREATE INDEX idx_clientes_apellidos    ON clientes (apellido_paterno, nombre);

-- 4.2 Vistas ----------------------------------------------------------------
-- Cartera de pólizas con datos de cliente, producto, agente y estado de cobranza
CREATE OR REPLACE VIEW vw_cartera_polizas AS
SELECT p.poliza_id, p.numero_poliza,
       CONCAT(c.nombre, ' ', c.apellido_paterno) AS cliente,
       e.nombre AS estado, r.nombre AS ramo, pr.nombre AS producto,
       a.nombre_completo AS agente,
       p.fecha_inicio, p.fecha_fin, p.estatus,
       p.suma_asegurada, p.prima_anual,
       IFNULL(pg.pagado, 0) AS prima_pagada,
       p.prima_anual - IFNULL(pg.pagado, 0) AS saldo
FROM polizas p
JOIN clientes c   ON c.cliente_id   = p.cliente_id
JOIN estados e    ON e.estado_id    = c.estado_id
JOIN productos pr ON pr.producto_id = p.producto_id
JOIN ramos r      ON r.ramo_id      = pr.ramo_id
JOIN agentes a    ON a.agente_id    = p.agente_id
LEFT JOIN (SELECT poliza_id, SUM(monto) AS pagado
           FROM pagos_prima GROUP BY poliza_id) pg ON pg.poliza_id = p.poliza_id;

-- Siniestros con todo su contexto y el monto efectivamente pagado
CREATE OR REPLACE VIEW vw_siniestros_detalle AS
SELECT s.siniestro_id, p.numero_poliza, r.nombre AS ramo, t.nombre AS tipo_siniestro, t.severidad,
       CONCAT(c.nombre, ' ', c.apellido_paterno) AS cliente,
       s.fecha_ocurrencia, s.fecha_reporte,
       DATEDIFF(s.fecha_reporte, s.fecha_ocurrencia) AS dias_hasta_reporte,
       s.monto_reclamado, s.monto_aprobado,
       IFNULL(pg.pagado, 0) AS monto_pagado,
       s.estatus, s.ajustador_id
FROM siniestros s
JOIN polizas p          ON p.poliza_id   = s.poliza_id
JOIN clientes c         ON c.cliente_id  = p.cliente_id
JOIN tipos_siniestro t  ON t.tipo_id     = s.tipo_id
JOIN ramos r            ON r.ramo_id     = t.ramo_id
LEFT JOIN (SELECT siniestro_id, SUM(monto) AS pagado
           FROM pagos_siniestros GROUP BY siniestro_id) pg ON pg.siniestro_id = s.siniestro_id;

-- Bandeja de siniestros abiertos con antigüedad (se calcula contra la fecha actual)
CREATE OR REPLACE VIEW vw_siniestros_pendientes AS
SELECT d.siniestro_id, d.ramo, d.tipo_siniestro, d.cliente, d.estatus,
       d.fecha_reporte, DATEDIFF(CURDATE(), d.fecha_reporte) AS dias_abierto,
       d.monto_reclamado, d.monto_aprobado, d.monto_pagado,
       IFNULL(a.nombre_completo, 'SIN ASIGNAR') AS ajustador
FROM vw_siniestros_detalle d
LEFT JOIN ajustadores a ON a.ajustador_id = d.ajustador_id
WHERE d.estatus IN ('REPORTADO', 'EN_REVISION', 'APROBADO');

-- Indicador de siniestralidad por ramo (pagado / prima emitida)
CREATE OR REPLACE VIEW vw_siniestralidad_ramo AS
SELECT r.nombre AS ramo, pm.polizas, pm.prima_emitida,
       IFNULL(pg.siniestros_pagados, 0) AS siniestros_pagados,
       ROUND(100 * IFNULL(pg.siniestros_pagados, 0) / pm.prima_emitida, 2) AS siniestralidad_pct
FROM ramos r
JOIN (SELECT pr.ramo_id, COUNT(*) AS polizas, SUM(p.prima_anual) AS prima_emitida
      FROM polizas p JOIN productos pr ON pr.producto_id = p.producto_id
      GROUP BY pr.ramo_id) pm ON pm.ramo_id = r.ramo_id
LEFT JOIN (SELECT pr.ramo_id, SUM(ps.monto) AS siniestros_pagados
           FROM pagos_siniestros ps
           JOIN siniestros s ON s.siniestro_id = ps.siniestro_id
           JOIN polizas p    ON p.poliza_id    = s.poliza_id
           JOIN productos pr ON pr.producto_id = p.producto_id
           GROUP BY pr.ramo_id) pg ON pg.ramo_id = r.ramo_id;

-- 4.3 Consultas sobre las vistas
SELECT 'VISTA: cartera con saldo pendiente' AS Descripcion;
SELECT poliza_id, numero_poliza, cliente, ramo, estatus, prima_anual, prima_pagada, saldo
FROM vw_cartera_polizas WHERE saldo > 0 AND estatus = 'VENCIDA' ORDER BY saldo DESC LIMIT 5;

SELECT 'VISTA: siniestralidad por ramo' AS Descripcion;
SELECT * FROM vw_siniestralidad_ramo ORDER BY siniestralidad_pct DESC;

-- 4.4 Evidencia de optimización (revisar la columna key / partitions del resultado)
SELECT 'EXPLAIN: rango de fechas con idx_siniestros_fecha' AS Descripcion;
EXPLAIN SELECT siniestro_id, monto_reclamado FROM siniestros
WHERE fecha_ocurrencia BETWEEN '2025-01-01' AND '2025-03-31';

SELECT 'EXPLAIN: poda de particiones en la bitácora' AS Descripcion;
EXPLAIN SELECT * FROM bitacora_siniestros WHERE fecha_evento >= '2026-01-01' AND fecha_evento < '2027-01-01';

SELECT 'PARTICIONES de bitacora_siniestros' AS Descripcion;
SELECT partition_name AS particion, partition_description AS limite_anio, table_rows AS filas
FROM information_schema.partitions
WHERE table_schema = 'seguros_db' AND table_name = 'bitacora_siniestros'
ORDER BY partition_ordinal_position;
