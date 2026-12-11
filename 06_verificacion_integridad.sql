USE seguros_db;

/* ---------------------------------------------------------------------
   SECCIÓN 8: VERIFICACIÓN DE INTEGRIDAD Y CALIDAD DE DATOS
   Todas las filas de la verificación 8.2 deben mostrar 0 problemas.
   --------------------------------------------------------------------- */

-- 8.1 Conteo de registros por tabla (después de las pruebas de la sección 7)
SELECT '=== VERIFICACIÓN 8.1: registros por tabla ===' AS Info;
SELECT 'estados' AS tabla, COUNT(*) AS registros FROM estados
UNION ALL SELECT 'ramos', COUNT(*) FROM ramos
UNION ALL SELECT 'productos', COUNT(*) FROM productos
UNION ALL SELECT 'tipos_siniestro', COUNT(*) FROM tipos_siniestro
UNION ALL SELECT 'agentes', COUNT(*) FROM agentes
UNION ALL SELECT 'ajustadores', COUNT(*) FROM ajustadores
UNION ALL SELECT 'clientes', COUNT(*) FROM clientes
UNION ALL SELECT 'polizas', COUNT(*) FROM polizas
UNION ALL SELECT 'pagos_prima', COUNT(*) FROM pagos_prima
UNION ALL SELECT 'siniestros', COUNT(*) FROM siniestros
UNION ALL SELECT 'pagos_siniestros', COUNT(*) FROM pagos_siniestros
UNION ALL SELECT 'tabla_mortalidad', COUNT(*) FROM tabla_mortalidad
UNION ALL SELECT 'bitacora_siniestros', COUNT(*) FROM bitacora_siniestros;

-- 8.2 Reglas de negocio e integridad (esperado: 0 en todas)
SELECT '=== VERIFICACIÓN 8.2: reglas de negocio (esperado 0 problemas) ===' AS Info;
SELECT 'Pólizas con vigencia inválida' AS verificacion, COUNT(*) AS registros_con_problema
FROM polizas WHERE fecha_fin <= fecha_inicio
UNION ALL
SELECT 'Siniestros fuera de la vigencia de su póliza', COUNT(*)
FROM siniestros s JOIN polizas p ON p.poliza_id = s.poliza_id
WHERE s.fecha_ocurrencia < p.fecha_inicio OR s.fecha_ocurrencia > p.fecha_fin
UNION ALL
SELECT 'Siniestros cuyo tipo pertenece a otro ramo', COUNT(*)
FROM siniestros s
JOIN polizas p         ON p.poliza_id    = s.poliza_id
JOIN productos pr      ON pr.producto_id = p.producto_id
JOIN tipos_siniestro t ON t.tipo_id      = s.tipo_id
WHERE t.ramo_id <> pr.ramo_id
UNION ALL
SELECT 'Siniestros con monto reclamado mayor a la suma asegurada', COUNT(*)
FROM siniestros s JOIN polizas p ON p.poliza_id = s.poliza_id
WHERE s.monto_reclamado > p.suma_asegurada
UNION ALL
SELECT 'Siniestros PAGADOS cuyos pagos no igualan lo aprobado', COUNT(*)
FROM siniestros s
LEFT JOIN (SELECT siniestro_id, SUM(monto) AS pagado FROM pagos_siniestros GROUP BY siniestro_id) pg
       ON pg.siniestro_id = s.siniestro_id
WHERE s.estatus = 'PAGADO' AND IFNULL(pg.pagado, 0) <> s.monto_aprobado
UNION ALL
SELECT 'Siniestros con pagos mayores al monto aprobado', COUNT(*)
FROM siniestros s
JOIN (SELECT siniestro_id, SUM(monto) AS pagado FROM pagos_siniestros GROUP BY siniestro_id) pg
  ON pg.siniestro_id = s.siniestro_id
WHERE pg.pagado > IFNULL(s.monto_aprobado, 0)
UNION ALL
SELECT 'Siniestros sin ajustador que ya no están REPORTADOS', COUNT(*)
FROM siniestros WHERE ajustador_id IS NULL AND estatus <> 'REPORTADO'
UNION ALL
SELECT 'Pólizas con pagos de prima mayores a la prima anual', COUNT(*)
FROM polizas p
JOIN (SELECT poliza_id, SUM(monto) AS pagado FROM pagos_prima GROUP BY poliza_id) pg ON pg.poliza_id = p.poliza_id
WHERE pg.pagado > p.prima_anual
UNION ALL
SELECT 'Correos electrónicos duplicados', COUNT(*)
FROM (SELECT email FROM clientes GROUP BY email HAVING COUNT(*) > 1) d;

-- 8.3 Cobertura de la tabla de mortalidad frente a las edades de la cartera de vida
SELECT '=== VERIFICACIÓN 8.3: edades de la cartera de vida cubiertas por la tabla qx ===' AS Info;
SELECT COUNT(*) AS polizas_vida,
       SUM(CASE WHEN tm.qx IS NULL THEN 1 ELSE 0 END) AS sin_qx
FROM polizas p
JOIN productos pr ON pr.producto_id = p.producto_id
JOIN clientes c   ON c.cliente_id   = p.cliente_id
LEFT JOIN tabla_mortalidad tm ON tm.edad = fn_edad(c.fecha_nacimiento, p.fecha_inicio) AND tm.sexo = c.sexo
WHERE pr.ramo_id = 2;

-- 8.4 Estado de las particiones tras las pruebas
SELECT '=== VERIFICACIÓN 8.4: filas por partición de la bitácora ===' AS Info;
SELECT partition_name AS particion, partition_description AS limite_anio, table_rows AS filas
FROM information_schema.partitions
WHERE table_schema = 'seguros_db' AND table_name = 'bitacora_siniestros'
ORDER BY partition_ordinal_position;

/* INTERPRETACIÓN
   - 8.1: todas las tablas con datos; bitácora con las 3 transiciones de la prueba 8.
   - 8.2: cualquier valor distinto de 0 indica datos que violan una regla de negocio.
   - 8.3: sin_qx debe ser 0; de lo contrario fn_qx lanzaría error al tarificar.
   - 8.4: las filas de la bitácora deben estar en la partición del año actual (p2026).
   FIN DEL SCRIPT */
