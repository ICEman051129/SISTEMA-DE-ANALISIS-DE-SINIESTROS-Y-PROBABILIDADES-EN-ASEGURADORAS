USE seguros_db;

/* ---------------------------------------------------------------------
   SECCIÓN 6: CONSULTAS DE ANÁLISIS (DML)
   Fecha de corte del análisis: 2026-11-23. Las consultas se ejecutan
   ANTES de las pruebas de la sección 7, que modifican datos.
   --------------------------------------------------------------------- */

-- @Q1 Cartera de pólizas por ramo
SELECT 'CONSULTA 1: Cartera de pólizas por ramo' AS Descripcion;
SELECT r.nombre AS ramo,
       COUNT(*) AS polizas,
       SUM(p.suma_asegurada) AS suma_asegurada_total,
       SUM(p.prima_anual) AS prima_total,
       ROUND(AVG(p.prima_anual), 2) AS prima_promedio
FROM polizas p
JOIN productos pr ON pr.producto_id = p.producto_id
JOIN ramos r      ON r.ramo_id      = pr.ramo_id
GROUP BY r.ramo_id, r.nombre
ORDER BY prima_total DESC;

-- @Q2 Clientes con mayor prima contratada
SELECT 'CONSULTA 2: Clientes con mayor prima contratada (2 o más pólizas)' AS Descripcion;
SELECT c.cliente_id,
       CONCAT(c.nombre, ' ', c.apellido_paterno) AS cliente,
       e.nombre AS estado,
       COUNT(p.poliza_id) AS polizas,
       SUM(p.prima_anual) AS prima_total
FROM clientes c
JOIN estados e  ON e.estado_id  = c.estado_id
JOIN polizas p  ON p.cliente_id = c.cliente_id
GROUP BY c.cliente_id, c.nombre, c.apellido_paterno, e.nombre
HAVING COUNT(p.poliza_id) >= 2
ORDER BY prima_total DESC
LIMIT 10;

-- @Q3 Frecuencia de siniestros por ramo y año (exposición en pólizas-año)
SELECT 'CONSULTA 3: Frecuencia de siniestros = siniestros / exposición' AS Descripcion;
WITH anios AS (
  SELECT 2023 AS anio UNION ALL SELECT 2024 UNION ALL SELECT 2025
),
exposicion AS (
  SELECT a.anio, pr.ramo_id,
         SUM(DATEDIFF(LEAST(p.fecha_fin, DATE(CONCAT(a.anio, '-12-31'))),
                      GREATEST(p.fecha_inicio, DATE(CONCAT(a.anio, '-01-01')))) + 1) / 365.0 AS polizas_anio
  FROM anios a
  JOIN polizas p    ON p.fecha_inicio <= DATE(CONCAT(a.anio, '-12-31'))
                   AND p.fecha_fin    >= DATE(CONCAT(a.anio, '-01-01'))
  JOIN productos pr ON pr.producto_id = p.producto_id
  GROUP BY a.anio, pr.ramo_id
),
numero AS (
  SELECT YEAR(s.fecha_ocurrencia) AS anio, pr.ramo_id, COUNT(*) AS siniestros
  FROM siniestros s
  JOIN polizas p    ON p.poliza_id    = s.poliza_id
  JOIN productos pr ON pr.producto_id = p.producto_id
  WHERE YEAR(s.fecha_ocurrencia) BETWEEN 2023 AND 2025
  GROUP BY YEAR(s.fecha_ocurrencia), pr.ramo_id
)
SELECT e.anio, r.nombre AS ramo,
       ROUND(e.polizas_anio, 2) AS exposicion_polizas_anio,
       IFNULL(n.siniestros, 0) AS siniestros,
       ROUND(IFNULL(n.siniestros, 0) / e.polizas_anio, 4) AS frecuencia
FROM exposicion e
JOIN ramos r      ON r.ramo_id = e.ramo_id
LEFT JOIN numero n ON n.anio = e.anio AND n.ramo_id = e.ramo_id
ORDER BY e.anio, frecuencia DESC;

-- @Q4 Severidad por tipo de siniestro
SELECT 'CONSULTA 4: Severidad (monto reclamado) por tipo de siniestro' AS Descripcion;
SELECT r.nombre AS ramo, t.nombre AS tipo_siniestro, t.severidad,
       COUNT(*) AS siniestros,
       ROUND(AVG(s.monto_reclamado), 2) AS severidad_media,
       MIN(s.monto_reclamado) AS minimo,
       MAX(s.monto_reclamado) AS maximo
FROM siniestros s
JOIN tipos_siniestro t ON t.tipo_id = s.tipo_id
JOIN ramos r           ON r.ramo_id = t.ramo_id
GROUP BY r.ramo_id, r.nombre, t.tipo_id, t.nombre, t.severidad
ORDER BY r.nombre, severidad_media DESC;

-- @Q5 Siniestralidad (loss ratio) por ramo
SELECT 'CONSULTA 5: Siniestralidad por ramo = pagado / prima emitida' AS Descripcion;
WITH primas AS (
  SELECT pr.ramo_id, COUNT(*) AS polizas, SUM(p.prima_anual) AS prima_emitida
  FROM polizas p JOIN productos pr ON pr.producto_id = p.producto_id
  GROUP BY pr.ramo_id
),
pagos AS (
  SELECT pr.ramo_id, SUM(ps.monto) AS siniestros_pagados
  FROM pagos_siniestros ps
  JOIN siniestros s ON s.siniestro_id = ps.siniestro_id
  JOIN polizas p    ON p.poliza_id    = s.poliza_id
  JOIN productos pr ON pr.producto_id = p.producto_id
  GROUP BY pr.ramo_id
)
SELECT r.nombre AS ramo, pm.polizas, pm.prima_emitida,
       IFNULL(pg.siniestros_pagados, 0) AS siniestros_pagados,
       ROUND(100 * IFNULL(pg.siniestros_pagados, 0) / pm.prima_emitida, 2) AS siniestralidad_pct
FROM primas pm
JOIN ramos r      ON r.ramo_id = pm.ramo_id
LEFT JOIN pagos pg ON pg.ramo_id = pm.ramo_id
ORDER BY siniestralidad_pct DESC;

-- @Q6 Prima pura (frecuencia x severidad) frente a la prima promedio cobrada
SELECT 'CONSULTA 6: Prima pura = frecuencia x severidad vs prima cobrada' AS Descripcion;
WITH expo AS (
  SELECT pr.ramo_id,
         SUM(DATEDIFF(LEAST(p.fecha_fin, DATE('2026-11-23')), p.fecha_inicio) + 1) / 365.0 AS polizas_anio,
         AVG(p.prima_anual) AS prima_promedio
  FROM polizas p JOIN productos pr ON pr.producto_id = p.producto_id
  WHERE p.fecha_inicio <= DATE('2026-11-23')
  GROUP BY pr.ramo_id
),
costo AS (
  SELECT pr.ramo_id, COUNT(*) AS siniestros_pagables, SUM(s.monto_aprobado) AS costo_total
  FROM siniestros s
  JOIN polizas p    ON p.poliza_id    = s.poliza_id
  JOIN productos pr ON pr.producto_id = p.producto_id
  WHERE s.estatus IN ('APROBADO', 'PAGADO')
  GROUP BY pr.ramo_id
),
tarifa AS (
  SELECT e.ramo_id, e.polizas_anio, e.prima_promedio,
         IFNULL(c.siniestros_pagables, 0) / e.polizas_anio AS frecuencia,
         IFNULL(c.costo_total / c.siniestros_pagables, 0)  AS severidad
  FROM expo e LEFT JOIN costo c ON c.ramo_id = e.ramo_id
)
SELECT r.nombre AS ramo,
       ROUND(t.polizas_anio, 1) AS exposicion,
       ROUND(t.frecuencia, 4) AS frecuencia,
       ROUND(t.severidad, 2) AS severidad,
       ROUND(t.frecuencia * t.severidad, 2) AS prima_pura,
       ROUND(t.prima_promedio, 2) AS prima_promedio_cobrada,
       ROUND(t.prima_promedio / NULLIF(t.frecuencia * t.severidad, 0), 2) AS veces_prima_pura
FROM tarifa t JOIN ramos r ON r.ramo_id = t.ramo_id
ORDER BY veces_prima_pura;

-- @Q7 Siniestros pendientes con antigüedad
SELECT 'CONSULTA 7: Siniestros abiertos ordenados por antigüedad' AS Descripcion;
SELECT s.siniestro_id, r.nombre AS ramo, t.nombre AS tipo, s.estatus, s.fecha_reporte,
       DATEDIFF(DATE('2026-11-23'), s.fecha_reporte) AS dias_abierto,
       s.monto_reclamado,
       IFNULL(a.nombre_completo, 'SIN ASIGNAR') AS ajustador
FROM siniestros s
JOIN tipos_siniestro t ON t.tipo_id = s.tipo_id
JOIN ramos r           ON r.ramo_id = t.ramo_id
LEFT JOIN ajustadores a ON a.ajustador_id = s.ajustador_id
WHERE s.estatus IN ('REPORTADO', 'EN_REVISION', 'APROBADO')
ORDER BY dias_abierto DESC
LIMIT 10;

-- @Q8 Ranking de agentes
SELECT 'CONSULTA 8: Ranking de agentes por prima colocada' AS Descripcion;
SELECT RANK() OVER (ORDER BY SUM(p.prima_anual) DESC) AS posicion,
       a.nombre_completo AS agente,
       COUNT(*) AS polizas,
       SUM(p.prima_anual) AS prima_colocada,
       ROUND(SUM(p.prima_anual * a.comision_pct), 2) AS comision_devengada
FROM agentes a
JOIN polizas p ON p.agente_id = a.agente_id
GROUP BY a.agente_id, a.nombre_completo
ORDER BY posicion;

-- @Q9 Clientes con siniestros recurrentes
SELECT 'CONSULTA 9: Clientes con 2 o más siniestros' AS Descripcion;
SELECT c.cliente_id,
       CONCAT(c.nombre, ' ', c.apellido_paterno) AS cliente,
       COUNT(s.siniestro_id) AS siniestros,
       SUM(s.monto_reclamado) AS monto_reclamado_total,
       MIN(s.fecha_ocurrencia) AS primer_siniestro,
       MAX(s.fecha_ocurrencia) AS ultimo_siniestro
FROM clientes c
JOIN polizas p    ON p.cliente_id = c.cliente_id
JOIN siniestros s ON s.poliza_id  = p.poliza_id
GROUP BY c.cliente_id, c.nombre, c.apellido_paterno
HAVING COUNT(s.siniestro_id) >= 2
ORDER BY siniestros DESC, monto_reclamado_total DESC;

-- @Q10 Pólizas cuyo costo de siniestros supera la prima (subconsulta correlacionada)
SELECT 'CONSULTA 10: Pólizas con costo de siniestros mayor a la prima' AS Descripcion;
SELECT p.poliza_id, p.numero_poliza, r.nombre AS ramo, p.prima_anual,
       (SELECT SUM(s.monto_aprobado) FROM siniestros s
         WHERE s.poliza_id = p.poliza_id AND s.estatus IN ('APROBADO', 'PAGADO')) AS costo_siniestros
FROM polizas p
JOIN productos pr ON pr.producto_id = p.producto_id
JOIN ramos r      ON r.ramo_id      = pr.ramo_id
WHERE (SELECT SUM(s.monto_aprobado) FROM siniestros s
        WHERE s.poliza_id = p.poliza_id AND s.estatus IN ('APROBADO', 'PAGADO')) > p.prima_anual
ORDER BY costo_siniestros DESC
LIMIT 10;

-- @Q11 Tiempos de reporte y de pago por ramo
SELECT 'CONSULTA 11: Tiempo promedio de reporte y de primer pago por ramo' AS Descripcion;
WITH primer_pago AS (
  SELECT siniestro_id, MIN(fecha_pago) AS fecha_primer_pago
  FROM pagos_siniestros GROUP BY siniestro_id
)
SELECT r.nombre AS ramo,
       COUNT(*) AS siniestros,
       ROUND(AVG(DATEDIFF(s.fecha_reporte, s.fecha_ocurrencia)), 1) AS dias_hasta_reporte,
       ROUND(AVG(DATEDIFF(pp.fecha_primer_pago, s.fecha_reporte)), 1) AS dias_hasta_primer_pago
FROM siniestros s
JOIN tipos_siniestro t ON t.tipo_id = s.tipo_id
JOIN ramos r           ON r.ramo_id = t.ramo_id
LEFT JOIN primer_pago pp ON pp.siniestro_id = s.siniestro_id
GROUP BY r.ramo_id, r.nombre
ORDER BY dias_hasta_primer_pago;

-- @Q12 Probabilidad de fallecimiento y prima de riesgo (ramo vida)
SELECT 'CONSULTA 12: Vida - probabilidad qx y prima de riesgo esperada' AS Descripcion;
SELECT p.numero_poliza, c.sexo,
       fn_edad(c.fecha_nacimiento, p.fecha_inicio) AS edad_emision,
       p.suma_asegurada, tm.qx,
       ROUND(p.suma_asegurada * tm.qx, 2) AS prima_riesgo_esperada,
       p.prima_anual,
       ROUND(p.prima_anual / (p.suma_asegurada * tm.qx), 2) AS veces_prima_riesgo
FROM polizas p
JOIN productos pr ON pr.producto_id = p.producto_id
JOIN ramos r      ON r.ramo_id      = pr.ramo_id
JOIN clientes c   ON c.cliente_id   = p.cliente_id
JOIN tabla_mortalidad tm ON tm.edad = fn_edad(c.fecha_nacimiento, p.fecha_inicio)
                        AND tm.sexo = c.sexo
WHERE r.nombre = 'VIDA'
ORDER BY tm.qx DESC
LIMIT 10;

-- @Q13 Morosidad en pólizas vencidas
SELECT 'CONSULTA 13: Pólizas vencidas con saldo pendiente de cobranza' AS Descripcion;
SELECT p.numero_poliza,
       CONCAT(c.nombre, ' ', c.apellido_paterno) AS cliente,
       p.fecha_fin, p.prima_anual,
       IFNULL(SUM(pp.monto), 0) AS pagado,
       p.prima_anual - IFNULL(SUM(pp.monto), 0) AS saldo_pendiente
FROM polizas p
JOIN clientes c         ON c.cliente_id = p.cliente_id
LEFT JOIN pagos_prima pp ON pp.poliza_id = p.poliza_id
WHERE p.estatus = 'VENCIDA'
GROUP BY p.poliza_id, p.numero_poliza, c.nombre, c.apellido_paterno, p.fecha_fin, p.prima_anual
HAVING p.prima_anual - IFNULL(SUM(pp.monto), 0) > 0
ORDER BY saldo_pendiente DESC
LIMIT 10;

-- @Q14 Evolución mensual con acumulado, variación y promedio móvil
SELECT 'CONSULTA 14: Siniestros por mes de 2025 con funciones de ventana' AS Descripcion;
WITH mensual AS (
  SELECT DATE_FORMAT(fecha_ocurrencia, '%Y-%m') AS mes,
         COUNT(*) AS siniestros,
         SUM(monto_reclamado) AS monto_reclamado
  FROM siniestros
  WHERE fecha_ocurrencia >= '2025-01-01' AND fecha_ocurrencia < '2026-01-01'
  GROUP BY DATE_FORMAT(fecha_ocurrencia, '%Y-%m')
)
SELECT mes, siniestros, monto_reclamado,
       SUM(siniestros) OVER (ORDER BY mes) AS siniestros_acumulados,
       siniestros - LAG(siniestros) OVER (ORDER BY mes) AS variacion_vs_mes_anterior,
       ROUND(AVG(siniestros) OVER (ORDER BY mes ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 2) AS promedio_movil_3m
FROM mensual
ORDER BY mes;

-- @Q15 Concentración geográfica de la exposición
SELECT 'CONSULTA 15: Concentración de suma asegurada por estado' AS Descripcion;
SELECT e.region, e.nombre AS estado,
       COUNT(p.poliza_id) AS polizas,
       SUM(p.suma_asegurada) AS suma_asegurada,
       ROUND(100 * SUM(p.suma_asegurada) / SUM(SUM(p.suma_asegurada)) OVER (), 2) AS pct_exposicion
FROM polizas p
JOIN clientes c ON c.cliente_id = p.cliente_id
JOIN estados e  ON e.estado_id  = c.estado_id
GROUP BY e.region, e.estado_id, e.nombre
ORDER BY pct_exposicion DESC
LIMIT 8;

-- @Q16 Resultado técnico por producto
SELECT 'CONSULTA 16: Resultado técnico = prima - comisiones - siniestros pagados' AS Descripcion;
WITH prim AS (
  SELECT p.producto_id, COUNT(*) AS polizas,
         SUM(p.prima_anual) AS prima_emitida,
         SUM(p.prima_anual * a.comision_pct) AS comisiones
  FROM polizas p JOIN agentes a ON a.agente_id = p.agente_id
  GROUP BY p.producto_id
),
sinies AS (
  SELECT p.producto_id, SUM(ps.monto) AS siniestros_pagados
  FROM pagos_siniestros ps
  JOIN siniestros s ON s.siniestro_id = ps.siniestro_id
  JOIN polizas p    ON p.poliza_id    = s.poliza_id
  GROUP BY p.producto_id
)
SELECT pr.nombre AS producto, prim.polizas, prim.prima_emitida,
       ROUND(prim.comisiones, 2) AS comisiones,
       IFNULL(sn.siniestros_pagados, 0) AS siniestros_pagados,
       ROUND(prim.prima_emitida - prim.comisiones - IFNULL(sn.siniestros_pagados, 0), 2) AS resultado_tecnico,
       ROUND(100 * (prim.prima_emitida - prim.comisiones - IFNULL(sn.siniestros_pagados, 0)) / prim.prima_emitida, 2) AS margen_pct
FROM prim
JOIN productos pr   ON pr.producto_id = prim.producto_id
LEFT JOIN sinies sn ON sn.producto_id = prim.producto_id
ORDER BY resultado_tecnico DESC;

-- @Q17 Los 3 siniestros más costosos de cada ramo
SELECT 'CONSULTA 17: Top 3 de siniestros por ramo (ROW_NUMBER)' AS Descripcion;
SELECT ramo, siniestro_id, tipo_siniestro, monto_reclamado, estatus
FROM (
  SELECT r.nombre AS ramo, s.siniestro_id, t.nombre AS tipo_siniestro, s.monto_reclamado, s.estatus,
         ROW_NUMBER() OVER (PARTITION BY r.ramo_id ORDER BY s.monto_reclamado DESC) AS posicion
  FROM siniestros s
  JOIN tipos_siniestro t ON t.tipo_id = s.tipo_id
  JOIN ramos r           ON r.ramo_id = t.ramo_id
) x
WHERE posicion <= 3
ORDER BY ramo, monto_reclamado DESC;

-- @Q18 Probabilidad empírica de siniestro por ramo
SELECT 'CONSULTA 18: Probabilidad empírica de tener al menos un siniestro' AS Descripcion;
SELECT r.nombre AS ramo,
       COUNT(DISTINCT p.poliza_id) AS polizas,
       COUNT(DISTINCT s.poliza_id) AS polizas_con_siniestro,
       ROUND(COUNT(DISTINCT s.poliza_id) * 1.0 / COUNT(DISTINCT p.poliza_id), 4) AS probabilidad_empirica
FROM polizas p
JOIN productos pr    ON pr.producto_id = p.producto_id
JOIN ramos r         ON r.ramo_id      = pr.ramo_id
LEFT JOIN siniestros s ON s.poliza_id  = p.poliza_id
GROUP BY r.ramo_id, r.nombre
ORDER BY probabilidad_empirica DESC;
