-- Ejecuta el proyecto completo en orden.
-- Uso (desde la RAÍZ del repositorio):
--   mysql -u root -p --default-character-set=utf8mb4 --table < sql/00_ejecutar_todo.sql
-- Requisito previo (una vez): SET GLOBAL log_bin_trust_function_creators = 1;

SOURCE sql/01_esquema_y_datos.sql;
SOURCE sql/02_indices_y_vistas.sql;
SOURCE sql/03_rutinas_y_triggers.sql;
SOURCE sql/04_consultas_analisis.sql;
SOURCE sql/05_pruebas_transacciones.sql;
SOURCE sql/06_verificacion_integridad.sql;
