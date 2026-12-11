-- trabajo_final_seguros.sql: script completo (las 6 partes en orden), para MySQL Workbench o cliente mysql

-- ===== 01_esquema_y_datos.sql =====
/* =====================================================================
   TRABAJO FINAL - ADMINISTRACIÓN Y MANEJO DE BASES DE DATOS
   Benemérita y Centenaria Universidad Michoacana de San Nicolás de Hidalgo
   Facultad de Actuaría y Ciencia de Datos
   Alumno: Mikel Augusto Marín Rodríguez

   BASE DE DATOS : seguros_db
   SISTEMA       : Análisis de siniestros y probabilidades en aseguradoras
   MOTOR         : MySQL 8.0.16 o superior (InnoDB, CHECK, CTE y funciones de ventana)

   CONTENIDO
     SECCIÓN 1  Limpieza del entorno
     SECCIÓN 2  Esquema físico (tablas, llaves, restricciones, partición)
     SECCIÓN 3  Datos de prueba (cartera sintética, corte 2026-11-23)
     SECCIÓN 4  Optimización (índices y vistas)
     SECCIÓN 5  Funciones, procedimientos almacenados y disparadores
     SECCIÓN 6  Consultas de análisis (18 consultas, DML)
     SECCIÓN 7  Pruebas de transacciones (COMMIT, ROLLBACK, SAVEPOINT)
     SECCIÓN 8  Verificación de integridad y calidad de datos
   ===================================================================== */

SET NAMES utf8mb4;

/* ---------------------------------------------------------------------
   SECCIÓN 1: LIMPIEZA DEL ENTORNO
   Se eliminan objetos en orden inverso a sus dependencias para que el
   script pueda ejecutarse varias veces sin errores.
   --------------------------------------------------------------------- */
CREATE DATABASE IF NOT EXISTS seguros_db
  CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE seguros_db;

DROP VIEW IF EXISTS vw_siniestralidad_ramo;
DROP VIEW IF EXISTS vw_siniestros_pendientes;
DROP VIEW IF EXISTS vw_siniestros_detalle;
DROP VIEW IF EXISTS vw_cartera_polizas;

DROP PROCEDURE IF EXISTS sp_emitir_poliza;
DROP PROCEDURE IF EXISTS sp_registrar_siniestro;
DROP PROCEDURE IF EXISTS sp_resolver_siniestro;
DROP PROCEDURE IF EXISTS sp_pagar_siniestro;
DROP PROCEDURE IF EXISTS sp_cancelar_poliza;
DROP PROCEDURE IF EXISTS sp_actualizar_estatus_polizas;
DROP FUNCTION  IF EXISTS fn_edad;
DROP FUNCTION  IF EXISTS fn_qx;
DROP FUNCTION  IF EXISTS fn_prima_riesgo_vida;

DROP TABLE IF EXISTS bitacora_siniestros;
DROP TABLE IF EXISTS pagos_siniestros;
DROP TABLE IF EXISTS siniestros;
DROP TABLE IF EXISTS pagos_prima;
DROP TABLE IF EXISTS polizas;
DROP TABLE IF EXISTS clientes;
DROP TABLE IF EXISTS ajustadores;
DROP TABLE IF EXISTS agentes;
DROP TABLE IF EXISTS tipos_siniestro;
DROP TABLE IF EXISTS productos;
DROP TABLE IF EXISTS tabla_mortalidad;
DROP TABLE IF EXISTS ramos;
DROP TABLE IF EXISTS estados;

/* ---------------------------------------------------------------------
   SECCIÓN 2: ESQUEMA FÍSICO
   Diseño en 3FN: catálogos separados (estados, ramos, productos, tipos),
   sin datos derivados almacenados (edad, saldo, monto pagado) y con
   restricciones PK, FK, UNIQUE, NOT NULL, DEFAULT y CHECK.
   Nota: ninguna restricción CHECK usa columnas que participen en una FK.
   --------------------------------------------------------------------- */

-- 2.1 Catálogos -------------------------------------------------------
CREATE TABLE estados (
  estado_id  TINYINT UNSIGNED NOT NULL AUTO_INCREMENT,
  nombre     VARCHAR(40) NOT NULL,
  region     ENUM('NORTE','CENTRO','OCCIDENTE','SUR','SURESTE') NOT NULL,
  PRIMARY KEY (estado_id),
  CONSTRAINT uq_estados_nombre UNIQUE (nombre)
) ENGINE=InnoDB COMMENT='Catálogo de entidades federativas y su región';

CREATE TABLE ramos (
  ramo_id      TINYINT UNSIGNED NOT NULL AUTO_INCREMENT,
  nombre       VARCHAR(30) NOT NULL,
  descripcion  VARCHAR(150),
  PRIMARY KEY (ramo_id),
  CONSTRAINT uq_ramos_nombre UNIQUE (nombre)
) ENGINE=InnoDB COMMENT='Ramos de seguros: autos, vida, gastos médicos y hogar';

CREATE TABLE productos (
  producto_id         SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT,
  ramo_id             TINYINT UNSIGNED NOT NULL,
  nombre              VARCHAR(60) NOT NULL,
  prima_base          DECIMAL(12,2) NOT NULL,
  tasa_prima          DECIMAL(8,6) NOT NULL DEFAULT 0,
  suma_asegurada_max  DECIMAL(14,2) NOT NULL,
  deducible_pct       DECIMAL(5,4) NOT NULL DEFAULT 0,
  activo              BOOLEAN NOT NULL DEFAULT TRUE,
  PRIMARY KEY (producto_id),
  CONSTRAINT uq_productos_nombre UNIQUE (nombre),
  CONSTRAINT fk_productos_ramo FOREIGN KEY (ramo_id) REFERENCES ramos (ramo_id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT chk_productos_prima_base CHECK (prima_base > 0),
  CONSTRAINT chk_productos_tasa CHECK (tasa_prima >= 0),
  CONSTRAINT chk_productos_suma_max CHECK (suma_asegurada_max > 0),
  CONSTRAINT chk_productos_deducible CHECK (deducible_pct BETWEEN 0 AND 1)
) ENGINE=InnoDB COMMENT='Productos comercializados; prima = prima_base + suma_asegurada * tasa_prima';

CREATE TABLE tipos_siniestro (
  tipo_id     TINYINT UNSIGNED NOT NULL AUTO_INCREMENT,
  ramo_id     TINYINT UNSIGNED NOT NULL,
  nombre      VARCHAR(50) NOT NULL,
  severidad   ENUM('LEVE','MODERADO','GRAVE') NOT NULL,
  PRIMARY KEY (tipo_id),
  CONSTRAINT uq_tipos_ramo_nombre UNIQUE (ramo_id, nombre),
  CONSTRAINT fk_tipos_ramo FOREIGN KEY (ramo_id) REFERENCES ramos (ramo_id)
    ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB COMMENT='Catálogo de tipos de siniestro por ramo';

CREATE TABLE tabla_mortalidad (
  edad   TINYINT UNSIGNED NOT NULL,
  sexo   ENUM('M','F') NOT NULL,
  qx     DECIMAL(10,8) NOT NULL,
  PRIMARY KEY (edad, sexo),
  CONSTRAINT chk_mortalidad_qx CHECK (qx >= 0 AND qx <= 1),
  CONSTRAINT chk_mortalidad_edad CHECK (edad BETWEEN 0 AND 120)
) ENGINE=InnoDB COMMENT='Probabilidad anual de fallecimiento qx (tabla simulada con fines académicos)';

-- 2.2 Personas y fuerza de ventas ---------------------------------------
CREATE TABLE agentes (
  agente_id        SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT,
  nombre_completo  VARCHAR(100) NOT NULL,
  comision_pct     DECIMAL(5,4) NOT NULL,
  fecha_ingreso    DATE NOT NULL,
  activo           BOOLEAN NOT NULL DEFAULT TRUE,
  PRIMARY KEY (agente_id),
  CONSTRAINT chk_agentes_comision CHECK (comision_pct BETWEEN 0 AND 0.30)
) ENGINE=InnoDB COMMENT='Agentes de seguros y su porcentaje de comisión';

CREATE TABLE ajustadores (
  ajustador_id     SMALLINT UNSIGNED NOT NULL AUTO_INCREMENT,
  nombre_completo  VARCHAR(100) NOT NULL,
  ramo_id          TINYINT UNSIGNED NOT NULL,
  fecha_ingreso    DATE NOT NULL,
  activo           BOOLEAN NOT NULL DEFAULT TRUE,
  PRIMARY KEY (ajustador_id),
  CONSTRAINT fk_ajustadores_ramo FOREIGN KEY (ramo_id) REFERENCES ramos (ramo_id)
    ON UPDATE CASCADE ON DELETE RESTRICT
) ENGINE=InnoDB COMMENT='Ajustadores de siniestros, especializados por ramo';

CREATE TABLE clientes (
  cliente_id        INT UNSIGNED NOT NULL AUTO_INCREMENT,
  nombre            VARCHAR(50) NOT NULL,
  apellido_paterno  VARCHAR(50) NOT NULL,
  apellido_materno  VARCHAR(50) NULL,
  fecha_nacimiento  DATE NOT NULL,
  sexo              ENUM('M','F') NOT NULL,
  email             VARCHAR(100) NOT NULL,
  telefono          VARCHAR(15),
  estado_id         TINYINT UNSIGNED NOT NULL,
  fecha_alta        DATE NOT NULL DEFAULT (CURRENT_DATE),
  PRIMARY KEY (cliente_id),
  CONSTRAINT uq_clientes_email UNIQUE (email),
  CONSTRAINT fk_clientes_estado FOREIGN KEY (estado_id) REFERENCES estados (estado_id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT chk_clientes_fechas CHECK (fecha_nacimiento < fecha_alta),
  CONSTRAINT chk_clientes_email CHECK (email LIKE '%_@_%._%')
) ENGINE=InnoDB COMMENT='Asegurados (la edad se calcula, no se almacena)';

-- 2.3 Núcleo del negocio ------------------------------------------------
CREATE TABLE polizas (
  poliza_id       INT UNSIGNED NOT NULL AUTO_INCREMENT,
  numero_poliza   VARCHAR(20) NOT NULL,
  cliente_id      INT UNSIGNED NOT NULL,
  producto_id     SMALLINT UNSIGNED NOT NULL,
  agente_id       SMALLINT UNSIGNED NOT NULL,
  fecha_inicio    DATE NOT NULL,
  fecha_fin       DATE NOT NULL,
  suma_asegurada  DECIMAL(14,2) NOT NULL,
  prima_anual     DECIMAL(12,2) NOT NULL,
  estatus         ENUM('VIGENTE','VENCIDA','CANCELADA') NOT NULL DEFAULT 'VIGENTE',
  PRIMARY KEY (poliza_id),
  CONSTRAINT uq_polizas_numero UNIQUE (numero_poliza),
  CONSTRAINT fk_polizas_cliente  FOREIGN KEY (cliente_id)  REFERENCES clientes (cliente_id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT fk_polizas_producto FOREIGN KEY (producto_id) REFERENCES productos (producto_id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT fk_polizas_agente   FOREIGN KEY (agente_id)   REFERENCES agentes (agente_id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT chk_polizas_vigencia CHECK (fecha_fin > fecha_inicio),
  CONSTRAINT chk_polizas_suma CHECK (suma_asegurada > 0),
  CONSTRAINT chk_polizas_prima CHECK (prima_anual > 0)
) ENGINE=InnoDB COMMENT='Contratos de seguro emitidos';

CREATE TABLE pagos_prima (
  pago_id      INT UNSIGNED NOT NULL AUTO_INCREMENT,
  poliza_id    INT UNSIGNED NOT NULL,
  fecha_pago   DATE NOT NULL,
  monto        DECIMAL(12,2) NOT NULL,
  metodo       ENUM('TARJETA','TRANSFERENCIA','EFECTIVO','DOMICILIACION') NOT NULL,
  PRIMARY KEY (pago_id),
  KEY idx_pagos_prima_poliza_fecha (poliza_id, fecha_pago),
  CONSTRAINT fk_pagos_prima_poliza FOREIGN KEY (poliza_id) REFERENCES polizas (poliza_id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT chk_pagos_prima_monto CHECK (monto > 0)
) ENGINE=InnoDB COMMENT='Cobranza: pagos de prima por póliza';

CREATE TABLE siniestros (
  siniestro_id      INT UNSIGNED NOT NULL AUTO_INCREMENT,
  poliza_id         INT UNSIGNED NOT NULL,
  tipo_id           TINYINT UNSIGNED NOT NULL,
  ajustador_id      SMALLINT UNSIGNED NULL,
  fecha_ocurrencia  DATE NOT NULL,
  fecha_reporte     DATE NOT NULL,
  monto_reclamado   DECIMAL(14,2) NOT NULL,
  monto_aprobado    DECIMAL(14,2) NULL,
  estatus           ENUM('REPORTADO','EN_REVISION','APROBADO','PAGADO','RECHAZADO') NOT NULL DEFAULT 'REPORTADO',
  descripcion       VARCHAR(200) NULL,
  PRIMARY KEY (siniestro_id),
  KEY idx_siniestros_poliza_fecha (poliza_id, fecha_ocurrencia),
  CONSTRAINT fk_siniestros_poliza    FOREIGN KEY (poliza_id)    REFERENCES polizas (poliza_id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT fk_siniestros_tipo      FOREIGN KEY (tipo_id)      REFERENCES tipos_siniestro (tipo_id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT fk_siniestros_ajustador FOREIGN KEY (ajustador_id) REFERENCES ajustadores (ajustador_id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT chk_siniestros_fechas CHECK (fecha_reporte >= fecha_ocurrencia),
  CONSTRAINT chk_siniestros_reclamado CHECK (monto_reclamado > 0),
  CONSTRAINT chk_siniestros_aprobado CHECK (monto_aprobado IS NULL OR monto_aprobado BETWEEN 0 AND monto_reclamado),
  CONSTRAINT chk_siniestros_coherencia CHECK (estatus NOT IN ('APROBADO','PAGADO') OR monto_aprobado IS NOT NULL)
) ENGINE=InnoDB COMMENT='Reclamaciones; el monto pagado se obtiene de pagos_siniestros';

CREATE TABLE pagos_siniestros (
  pago_siniestro_id  INT UNSIGNED NOT NULL AUTO_INCREMENT,
  siniestro_id       INT UNSIGNED NOT NULL,
  fecha_pago         DATE NOT NULL,
  monto              DECIMAL(14,2) NOT NULL,
  beneficiario       VARCHAR(100) NOT NULL,
  PRIMARY KEY (pago_siniestro_id),
  KEY idx_pagos_sin_siniestro_fecha (siniestro_id, fecha_pago),
  CONSTRAINT fk_pagos_sin_siniestro FOREIGN KEY (siniestro_id) REFERENCES siniestros (siniestro_id)
    ON UPDATE CASCADE ON DELETE RESTRICT,
  CONSTRAINT chk_pagos_sin_monto CHECK (monto > 0)
) ENGINE=InnoDB COMMENT='Pagos (totales o parciales) de siniestros aprobados';

-- 2.4 Auditoría con PARTICIONAMIENTO por año -----------------------------
-- MySQL no permite llaves foráneas en tablas particionadas, por eso la
-- bitácora guarda siniestro_id sin FK; la integridad la garantiza el trigger.
CREATE TABLE bitacora_siniestros (
  bitacora_id       BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  siniestro_id      INT UNSIGNED NOT NULL,
  estatus_anterior  VARCHAR(12) NULL,
  estatus_nuevo     VARCHAR(12) NOT NULL,
  usuario           VARCHAR(80) NOT NULL,
  fecha_evento      DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (bitacora_id, fecha_evento),
  KEY idx_bitacora_siniestro (siniestro_id)
) ENGINE=InnoDB COMMENT='Historial de cambios de estatus de siniestros (particionada por año)'
PARTITION BY RANGE (YEAR(fecha_evento)) (
  PARTITION p2024 VALUES LESS THAN (2025),
  PARTITION p2025 VALUES LESS THAN (2026),
  PARTITION p2026 VALUES LESS THAN (2027),
  PARTITION p2027 VALUES LESS THAN (2028),
  PARTITION pmax  VALUES LESS THAN MAXVALUE
);


/* ---------------------------------------------------------------------
   SECCIÓN 3: DATOS DE PRUEBA
   Cartera sintética y reproducible: 32 estados, 4 ramos, 9 productos,
   13 tipos de siniestro, 8 agentes, 6 ajustadores, 120 clientes,
   400 pólizas, 1,139 pagos de prima, 77 siniestros, 62 pagos de
   siniestros y una tabla de mortalidad simulada (edades 18 a 100).
   Los datos son ficticios; se cargan antes de crear los triggers.
   --------------------------------------------------------------------- */
-- (Datos sintéticos generados con semilla fija; corresponden a una cartera ficticia con fecha de corte 2026-11-23)

-- Estados (32 registros)
INSERT INTO estados (estado_id, nombre, region) VALUES
(1, 'Aguascalientes', 'OCCIDENTE'),
(2, 'Baja California', 'NORTE'),
(3, 'Baja California Sur', 'NORTE'),
(4, 'Campeche', 'SURESTE'),
(5, 'Chiapas', 'SUR'),
(6, 'Chihuahua', 'NORTE'),
(7, 'Ciudad de México', 'CENTRO'),
(8, 'Coahuila', 'NORTE'),
(9, 'Colima', 'OCCIDENTE'),
(10, 'Durango', 'NORTE'),
(11, 'Estado de México', 'CENTRO'),
(12, 'Guanajuato', 'OCCIDENTE'),
(13, 'Guerrero', 'SUR'),
(14, 'Hidalgo', 'CENTRO'),
(15, 'Jalisco', 'OCCIDENTE'),
(16, 'Michoacán', 'OCCIDENTE'),
(17, 'Morelos', 'CENTRO'),
(18, 'Nayarit', 'OCCIDENTE'),
(19, 'Nuevo León', 'NORTE'),
(20, 'Oaxaca', 'SUR'),
(21, 'Puebla', 'CENTRO'),
(22, 'Querétaro', 'CENTRO'),
(23, 'Quintana Roo', 'SURESTE'),
(24, 'San Luis Potosí', 'OCCIDENTE'),
(25, 'Sinaloa', 'NORTE'),
(26, 'Sonora', 'NORTE'),
(27, 'Tabasco', 'SURESTE'),
(28, 'Tamaulipas', 'NORTE'),
(29, 'Tlaxcala', 'CENTRO'),
(30, 'Veracruz', 'SURESTE'),
(31, 'Yucatán', 'SURESTE'),
(32, 'Zacatecas', 'OCCIDENTE');

-- Ramos (4 registros)
INSERT INTO ramos (ramo_id, nombre, descripcion) VALUES
(1, 'AUTOS', 'Automóviles: daños materiales, robo y responsabilidad civil'),
(2, 'VIDA', 'Vida temporal a un año'),
(3, 'GASTOS MEDICOS', 'Gastos médicos mayores individuales'),
(4, 'HOGAR', 'Daños a casa habitación y contenidos');

-- Productos (9 registros)
INSERT INTO productos (producto_id, ramo_id, nombre, prima_base, tasa_prima, suma_asegurada_max, deducible_pct) VALUES
(1, 1, 'Auto Básico RC', 2500, '0.004000', 300000, '0.1000'),
(2, 1, 'Auto Amplia', 4500, '0.018000', 600000, '0.0500'),
(3, 1, 'Auto Premium', 7000, '0.022000', 1200000, '0.0300'),
(4, 2, 'Vida Temporal 1 Año', 800, '0.000000', 5000000, '0.0000'),
(5, 2, 'Vida Familiar', 1200, '0.000000', 3000000, '0.0000'),
(6, 3, 'GM Individual Básico', 6500, '0.001600', 3000000, '0.1000'),
(7, 3, 'GM Individual Plus', 9000, '0.001500', 10000000, '0.0500'),
(8, 4, 'Hogar Esencial', 1500, '0.003000', 2000000, '0.0500'),
(9, 4, 'Hogar Integral', 2200, '0.004000', 5000000, '0.0300');

-- Tipos de siniestro (13 registros)
INSERT INTO tipos_siniestro (tipo_id, ramo_id, nombre, severidad) VALUES
(1, 1, 'Colisión', 'MODERADO'),
(2, 1, 'Robo total', 'GRAVE'),
(3, 1, 'Robo parcial', 'LEVE'),
(4, 1, 'Daños a terceros', 'MODERADO'),
(5, 2, 'Fallecimiento natural', 'GRAVE'),
(6, 2, 'Fallecimiento accidental', 'GRAVE'),
(7, 3, 'Hospitalización', 'GRAVE'),
(8, 3, 'Consulta y estudios', 'LEVE'),
(9, 3, 'Cirugía', 'GRAVE'),
(10, 4, 'Incendio', 'GRAVE'),
(11, 4, 'Robo en casa', 'MODERADO'),
(12, 4, 'Daños por agua', 'LEVE'),
(13, 4, 'Fenómeno natural', 'MODERADO');

-- Agentes (8 registros)
INSERT INTO agentes (agente_id, nombre_completo, comision_pct, fecha_ingreso, activo) VALUES
(1, 'Rodrigo Valdés Pineda', '0.1000', '2016-03-01', 1),
(2, 'Mónica Aguirre Salas', '0.1200', '2018-07-15', 1),
(3, 'Héctor Lemus Barrera', '0.0800', '2015-01-12', 1),
(4, 'Itzel Cortés Maldonado', '0.1500', '2020-02-03', 1),
(5, 'Raúl Ontiveros Gil', '0.1000', '2019-09-09', 1),
(6, 'Beatriz Arellano Pardo', '0.0900', '2021-05-20', 1),
(7, 'Gustavo Trejo Montes', '0.1200', '2017-11-30', 1),
(8, 'Natalia Bravo Ochoa', '0.1100', '2016-06-06', 0);

-- Ajustadores (6 registros)
INSERT INTO ajustadores (ajustador_id, nombre_completo, ramo_id, fecha_ingreso, activo) VALUES
(1, 'Armando Solís Rangel', 1, '2017-04-03', 1),
(2, 'Elena Fuentes Cano', 1, '2019-08-12', 1),
(3, 'Tomás Ibarra Lugo', 2, '2016-01-18', 1),
(4, 'Regina Palacios Soto', 3, '2018-10-01', 1),
(5, 'Emilio Tapia Navarro', 3, '2021-03-22', 1),
(6, 'Lorena Quiroz Beltrán', 4, '2020-06-08', 1);

-- Clientes (120 registros)
INSERT INTO clientes (cliente_id, nombre, apellido_paterno, apellido_materno, fecha_nacimiento, sexo, email, telefono, estado_id, fecha_alta) VALUES
(1, 'Javier', 'Torres', 'Aguilar', '1964-03-17', 'M', 'javier.torres1@example.com', '5579730911', 30, '2024-07-05'),
(2, 'Andrés', 'García', 'Herrera', '1998-12-26', 'M', 'andres.garcia2@example.com', '5556815188', 27, '2024-05-26'),
(3, 'Patricia', 'Aguilar', 'Castillo', '1982-09-21', 'F', 'patricia.aguilar3@example.com', '5569871689', 15, '2022-01-12'),
(4, 'Paola', 'Ramírez', 'Guerrero', '1992-09-04', 'F', 'paola.ramirez4@example.com', '5508196727', 22, '2022-09-11'),
(5, 'Andrés', 'Ortega', NULL, '1977-07-08', 'M', 'andres.ortega5@example.com', '5587663440', 21, '2022-12-12'),
(6, 'Paola', 'Reyes', 'Gómez', '1972-12-05', 'F', 'paola.reyes6@example.com', '5568045717', 30, '2022-07-30'),
(7, 'Rosa', 'Pérez', 'Vázquez', '1997-12-26', 'F', 'rosa.perez7@example.com', '5536270107', 7, '2024-03-26'),
(8, 'Ricardo', 'Sánchez', 'López', '1959-01-03', 'M', 'ricardo.sanchez8@example.com', '5599728379', 7, '2023-06-28'),
(9, 'Ana', 'Vázquez', 'Ortega', '1969-05-13', 'F', 'ana.vazquez9@example.com', '5566283601', 7, '2023-10-13'),
(10, 'Luis', 'Herrera', 'Gómez', '1986-09-15', 'M', 'luis.herrera10@example.com', '5517799229', 15, '2024-08-22'),
(11, 'Mariana', 'Jiménez', 'Mendoza', '1975-12-07', 'F', 'mariana.jimenez11@example.com', '4432080737', 16, '2025-02-28'),
(12, 'Jorge', 'Aguilar', 'Torres', '1974-08-16', 'M', 'jorge.aguilar12@example.com', '4432646861', 16, '2023-11-17'),
(13, 'Roberto', 'Pérez', 'Ramírez', '1996-08-14', 'M', 'roberto.perez13@example.com', '5558771884', 15, '2022-08-20'),
(14, 'Alejandro', 'García', 'Martínez', '1995-09-28', 'M', 'alejandro.garcia14@example.com', '5520525898', 30, '2023-09-16'),
(15, 'Diana', 'Medina', 'Ruiz', '1974-03-28', 'F', 'diana.medina15@example.com', '4434162105', 16, '2023-03-03'),
(16, 'Miguel', 'Torres', 'Flores', '1979-10-31', 'M', 'miguel.torres16@example.com', '4434106460', 16, '2024-12-14'),
(17, 'José', 'Cruz', 'López', '1963-06-03', 'M', 'jose.cruz17@example.com', '5579906593', 7, '2023-06-09'),
(18, 'Laura', 'Ortega', 'Gómez', '1999-12-21', 'F', 'laura.ortega18@example.com', '4435414659', 16, '2023-01-27'),
(19, 'Claudia', 'Díaz', 'Hernández', '1965-02-06', 'F', 'claudia.diaz19@example.com', '5540692566', 27, '2022-05-02'),
(20, 'Sofía', 'Medina', 'González', '1971-06-17', 'F', 'sofia.medina20@example.com', '5564230048', 19, '2022-12-04'),
(21, 'Mariana', 'González', 'Aguilar', '1963-01-09', 'F', 'mariana.gonzalez21@example.com', '5584585003', 6, '2023-12-26'),
(22, 'Iván', 'Guerrero', 'González', '1990-10-20', 'M', 'ivan.guerrero22@example.com', '5545355778', 11, '2024-01-08'),
(23, 'Claudia', 'Pérez', 'Aguilar', '1991-10-31', 'F', 'claudia.perez23@example.com', '5586021458', 30, '2022-02-09'),
(24, 'Miguel', 'García', 'Díaz', '1974-06-24', 'M', 'miguel.garcia24@example.com', '4436688281', 16, '2023-08-28'),
(25, 'Mariana', 'Díaz', 'Ramírez', '1982-11-06', 'F', 'mariana.diaz25@example.com', '4434484526', 16, '2022-01-27'),
(26, 'Pablo', 'Vázquez', 'Gómez', '1970-05-01', 'M', 'pablo.vazquez26@example.com', '4430180515', 16, '2025-09-15'),
(27, 'Alejandro', 'González', 'López', '1984-04-09', 'M', 'alejandro.gonzalez27@example.com', '5594157718', 15, '2022-06-12'),
(28, 'Rosa', 'Ruiz', 'Gómez', '1962-05-28', 'F', 'rosa.ruiz28@example.com', '5525688557', 19, '2022-01-28'),
(29, 'Ricardo', 'Silva', 'Jiménez', '1974-10-02', 'M', 'ricardo.silva29@example.com', '5532792645', 12, '2024-08-12'),
(30, 'Daniela', 'Herrera', 'Guerrero', '1994-11-15', 'F', 'daniela.herrera30@example.com', '5528144976', 7, '2022-07-10'),
(31, 'Gabriela', 'Flores', 'López', '1999-05-19', 'F', 'gabriela.flores31@example.com', '5588365506', 19, '2023-05-27'),
(32, 'Daniel', 'Díaz', 'Castillo', '1977-08-16', 'M', 'daniel.diaz32@example.com', '5577500314', 30, '2022-03-28'),
(33, 'Andrés', 'Torres', 'Ramírez', '1988-02-22', 'M', 'andres.torres33@example.com', '4431253739', 16, '2022-02-10'),
(34, 'Ana', 'Ruiz', 'Vázquez', '2001-10-24', 'F', 'ana.ruiz34@example.com', '5560288375', 7, '2023-06-18'),
(35, 'Lucía', 'Ramírez', 'Reyes', '1984-05-04', 'F', 'lucia.ramirez35@example.com', '4435473548', 16, '2025-11-14'),
(36, 'Fernanda', 'Rodríguez', 'Ruiz', '1959-11-11', 'F', 'fernanda.rodriguez36@example.com', '5588479188', 12, '2023-01-11'),
(37, 'Mariana', 'Ortega', 'Flores', '1987-04-22', 'F', 'mariana.ortega37@example.com', '5588619307', 6, '2022-10-24'),
(38, 'Paola', 'Guerrero', 'Torres', '1966-05-07', 'F', 'paola.guerrero38@example.com', '5568983298', 7, '2023-01-17'),
(39, 'Jorge', 'González', 'Silva', '1960-06-24', 'M', 'jorge.gonzalez39@example.com', '4438527220', 16, '2024-07-06'),
(40, 'Héctor', 'Aguilar', NULL, '1998-12-08', 'M', 'hector.aguilar40@example.com', '4436252807', 16, '2024-05-31'),
(41, 'Roberto', 'Ruiz', 'Guerrero', '1978-01-28', 'M', 'roberto.ruiz41@example.com', '5516632337', 31, '2024-07-31'),
(42, 'Óscar', 'Guerrero', 'Vázquez', '1992-12-18', 'M', 'oscar.guerrero42@example.com', '5578971331', 7, '2023-04-14'),
(43, 'Verónica', 'López', 'Pérez', '1973-04-06', 'F', 'veronica.lopez43@example.com', '5508244560', 27, '2024-05-12'),
(44, 'Daniela', 'Herrera', 'Gómez', '1998-10-18', 'F', 'daniela.herrera44@example.com', '4435769908', 16, '2025-12-30'),
(45, 'Ana', 'Jiménez', 'Gómez', '2002-02-19', 'F', 'ana.jimenez45@example.com', '4438791697', 16, '2024-08-03'),
(46, 'Jorge', 'Flores', 'González', '1957-05-21', 'M', 'jorge.flores46@example.com', '4430198152', 16, '2022-09-11'),
(47, 'Sofía', 'Flores', 'Castillo', '1997-01-17', 'F', 'sofia.flores47@example.com', '5560739273', 30, '2023-11-11'),
(48, 'Alejandra', 'Reyes', NULL, '1956-06-19', 'F', 'alejandra.reyes48@example.com', '5524385469', 11, '2023-10-19'),
(49, 'Iván', 'López', 'Ruiz', '1988-01-22', 'M', 'ivan.lopez49@example.com', '5511660330', 15, '2023-10-12'),
(50, 'Iván', 'Ramírez', 'Gómez', '1962-08-02', 'M', 'ivan.ramirez50@example.com', '5517805780', 19, '2022-05-11'),
(51, 'Pablo', 'Hernández', 'Cruz', '1963-03-04', 'M', 'pablo.hernandez51@example.com', '5507418288', 7, '2023-03-22'),
(52, 'Pablo', 'Herrera', 'Hernández', '1986-07-31', 'M', 'pablo.herrera52@example.com', '4436681792', 16, '2022-08-09'),
(53, 'Óscar', 'Rodríguez', 'Torres', '1985-03-29', 'M', 'oscar.rodriguez53@example.com', '4432983725', 16, '2022-12-06'),
(54, 'Jorge', 'García', 'Herrera', '1989-01-18', 'M', 'jorge.garcia54@example.com', '5558519043', 19, '2022-02-14'),
(55, 'Eduardo', 'Mendoza', 'Ortega', '1971-02-12', 'M', 'eduardo.mendoza55@example.com', '5527913729', 7, '2022-08-18'),
(56, 'Laura', 'Martínez', 'González', '1955-05-11', 'F', 'laura.martinez56@example.com', '4437942607', 16, '2023-11-11'),
(57, 'Alejandro', 'Herrera', 'Flores', '1994-10-26', 'M', 'alejandro.herrera57@example.com', '5574479674', 15, '2023-01-28'),
(58, 'Miguel', 'Mendoza', 'Díaz', '1957-09-30', 'M', 'miguel.mendoza58@example.com', '5513629586', 7, '2022-10-16'),
(59, 'Diana', 'Díaz', 'Morales', '1978-08-27', 'F', 'diana.diaz59@example.com', '5534269276', 12, '2022-09-30'),
(60, 'Eduardo', 'Chávez', 'Hernández', '2001-02-05', 'M', 'eduardo.chavez60@example.com', '5588498556', 27, '2023-01-26'),
(61, 'Héctor', 'Torres', 'Vázquez', '1989-10-03', 'M', 'hector.torres61@example.com', '5589650133', 21, '2022-07-11'),
(62, 'Lucía', 'Herrera', 'Pérez', '1994-01-24', 'F', 'lucia.herrera62@example.com', '5513617958', 27, '2023-05-30'),
(63, 'Héctor', 'Sánchez', 'Flores', '1982-11-12', 'M', 'hector.sanchez63@example.com', '5511387592', 12, '2024-10-12'),
(64, 'Sofía', 'González', 'Jiménez', '1996-10-30', 'F', 'sofia.gonzalez64@example.com', '5562107617', 11, '2023-04-09'),
(65, 'Lucía', 'Gómez', NULL, '1963-11-04', 'F', 'lucia.gomez65@example.com', '4438836152', 16, '2025-08-07'),
(66, 'Eduardo', 'Ramírez', 'Medina', '1993-12-29', 'M', 'eduardo.ramirez66@example.com', '5561994569', 22, '2023-06-12'),
(67, 'Sofía', 'Chávez', 'Herrera', '2001-12-27', 'F', 'sofia.chavez67@example.com', '5587464397', 12, '2022-06-16'),
(68, 'Daniela', 'Cruz', 'López', '1977-02-20', 'F', 'daniela.cruz68@example.com', '5515669796', 19, '2022-01-04'),
(69, 'Gabriela', 'Medina', 'Ortega', '1995-08-19', 'F', 'gabriela.medina69@example.com', '5565470567', 22, '2023-03-11'),
(70, 'Eduardo', 'Díaz', 'Silva', '1959-11-27', 'M', 'eduardo.diaz70@example.com', '5540330132', 7, '2022-05-10'),
(71, 'Diana', 'Jiménez', 'López', '2001-04-22', 'F', 'diana.jimenez71@example.com', '5531111960', 31, '2025-03-07'),
(72, 'Eduardo', 'Vázquez', 'Gómez', '1994-07-31', 'M', 'eduardo.vazquez72@example.com', '5582960179', 7, '2023-06-27'),
(73, 'Rosa', 'Aguilar', 'González', '1955-01-28', 'F', 'rosa.aguilar73@example.com', '5547892352', 15, '2022-05-03'),
(74, 'María', 'López', 'Rodríguez', '1996-11-01', 'F', 'maria.lopez74@example.com', '5505914833', 31, '2023-02-01'),
(75, 'Eduardo', 'Díaz', 'López', '1961-07-25', 'M', 'eduardo.diaz75@example.com', '5522238416', 21, '2023-09-14'),
(76, 'Karla', 'Rodríguez', 'Medina', '1970-12-20', 'F', 'karla.rodriguez76@example.com', '5594808534', 12, '2024-09-01'),
(77, 'Eduardo', 'González', 'Ramírez', '1995-10-03', 'M', 'eduardo.gonzalez77@example.com', '4434146175', 16, '2022-06-19'),
(78, 'Luis', 'Martínez', 'Cruz', '1994-01-10', 'M', 'luis.martinez78@example.com', '5505305147', 11, '2022-05-22'),
(79, 'Mariana', 'Díaz', 'Chávez', '1974-08-21', 'F', 'mariana.diaz79@example.com', '5576055384', 11, '2022-01-14'),
(80, 'Alejandra', 'Díaz', 'Guerrero', '1962-04-04', 'F', 'alejandra.diaz80@example.com', '5509072761', 15, '2022-08-11'),
(81, 'Laura', 'Ramírez', 'López', '1976-10-18', 'F', 'laura.ramirez81@example.com', '4430108752', 16, '2022-09-18'),
(82, 'Ricardo', 'Castillo', 'Mendoza', '1982-01-20', 'M', 'ricardo.castillo82@example.com', '5586316653', 30, '2022-03-22'),
(83, 'Daniela', 'Medina', 'Flores', '1976-06-03', 'F', 'daniela.medina83@example.com', '5513421723', 7, '2023-01-03'),
(84, 'Eduardo', 'Mendoza', 'Vázquez', '1996-11-07', 'M', 'eduardo.mendoza84@example.com', '5541047516', 6, '2025-10-26'),
(85, 'Mariana', 'Vázquez', 'Martínez', '1965-09-26', 'F', 'mariana.vazquez85@example.com', '5523595349', 11, '2024-03-22'),
(86, 'Eduardo', 'Pérez', 'Ruiz', '1979-07-25', 'M', 'eduardo.perez86@example.com', '5518244602', 22, '2024-06-26'),
(87, 'Roberto', 'Morales', 'Medina', '1955-09-07', 'M', 'roberto.morales87@example.com', '5520070091', 12, '2025-12-20'),
(88, 'Ricardo', 'Medina', 'Silva', '1968-12-25', 'M', 'ricardo.medina88@example.com', '5587781661', 7, '2023-03-10'),
(89, 'Alejandra', 'Sánchez', 'Gómez', '1962-07-03', 'F', 'alejandra.sanchez89@example.com', '4430040300', 16, '2022-05-13'),
(90, 'Claudia', 'Medina', 'Jiménez', '1962-10-03', 'F', 'claudia.medina90@example.com', '5593012670', 7, '2024-04-15'),
(91, 'Jorge', 'Medina', 'Mendoza', '1995-04-22', 'M', 'jorge.medina91@example.com', '5529923981', 12, '2022-06-13'),
(92, 'Ricardo', 'Reyes', 'Hernández', '1966-07-25', 'M', 'ricardo.reyes92@example.com', '5558129991', 15, '2024-09-12'),
(93, 'María', 'Ortega', 'Morales', '1997-03-28', 'F', 'maria.ortega93@example.com', '5566351676', 7, '2024-07-19'),
(94, 'Javier', 'Ruiz', 'Jiménez', '1972-07-30', 'M', 'javier.ruiz94@example.com', '4432643662', 16, '2022-05-05'),
(95, 'José', 'Ortega', 'Guerrero', '1970-08-06', 'M', 'jose.ortega95@example.com', '4434220426', 16, '2022-01-07'),
(96, 'Andrés', 'Castillo', 'García', '1987-09-24', 'M', 'andres.castillo96@example.com', '4438987041', 16, '2022-05-23'),
(97, 'Diana', 'Hernández', 'Herrera', '1964-06-10', 'F', 'diana.hernandez97@example.com', '5537827608', 22, '2022-08-28'),
(98, 'Laura', 'Pérez', 'López', '1972-01-30', 'F', 'laura.perez98@example.com', '4432238696', 16, '2023-07-09'),
(99, 'Claudia', 'Ramírez', 'Sánchez', '1966-05-07', 'F', 'claudia.ramirez99@example.com', '5501351006', 31, '2022-08-18'),
(100, 'Ana', 'Chávez', 'Castillo', '1997-07-28', 'F', 'ana.chavez100@example.com', '5543351658', 26, '2022-02-11'),
(101, 'Diana', 'García', 'Medina', '1964-06-14', 'F', 'diana.garcia101@example.com', '4430225021', 16, '2023-03-25'),
(102, 'José', 'Gómez', 'Castillo', '1965-07-27', 'M', 'jose.gomez102@example.com', '5518341908', 19, '2022-03-03'),
(103, 'Iván', 'Morales', 'Chávez', '1960-11-26', 'M', 'ivan.morales103@example.com', '4432223863', 16, '2024-05-21'),
(104, 'Lucía', 'Morales', 'Hernández', '1980-12-08', 'F', 'lucia.morales104@example.com', '5568542427', 7, '2024-01-15'),
(105, 'Fernando', 'Mendoza', 'Silva', '1998-12-24', 'M', 'fernando.mendoza105@example.com', '5547139360', 15, '2022-06-01'),
(106, 'María', 'Cruz', 'Ruiz', '1990-05-10', 'F', 'maria.cruz106@example.com', '4436433387', 16, '2022-11-13'),
(107, 'Sergio', 'Díaz', 'Guerrero', '1998-06-08', 'M', 'sergio.diaz107@example.com', '5544469403', 12, '2025-08-09'),
(108, 'Javier', 'Vázquez', 'Díaz', '1976-11-26', 'M', 'javier.vazquez108@example.com', '4435689651', 16, '2024-04-28'),
(109, 'Diana', 'Hernández', 'Reyes', '2002-01-04', 'F', 'diana.hernandez109@example.com', '5522098769', 12, '2022-04-08'),
(110, 'Ana', 'López', NULL, '1957-04-30', 'F', 'ana.lopez110@example.com', '5500282207', 15, '2023-11-08'),
(111, 'Héctor', 'Mendoza', 'González', '2001-10-09', 'M', 'hector.mendoza111@example.com', '4436244317', 16, '2023-02-04'),
(112, 'Gabriela', 'Silva', 'Morales', '1979-05-08', 'F', 'gabriela.silva112@example.com', '5577921415', 19, '2022-05-08'),
(113, 'Eduardo', 'Cruz', 'Jiménez', '1990-05-11', 'M', 'eduardo.cruz113@example.com', '4439903321', 16, '2022-10-02'),
(114, 'Alejandra', 'Torres', 'Vázquez', '1969-02-04', 'F', 'alejandra.torres114@example.com', '4433129471', 16, '2025-10-02'),
(115, 'Jorge', 'Aguilar', 'Chávez', '1988-07-21', 'M', 'jorge.aguilar115@example.com', '4436579837', 16, '2022-09-01'),
(116, 'Claudia', 'Cruz', 'Flores', '1968-06-30', 'F', 'claudia.cruz116@example.com', '5545011459', 26, '2022-07-04'),
(117, 'Gabriela', 'Hernández', 'Herrera', '1993-08-03', 'F', 'gabriela.hernandez117@example.com', '5500748514', 7, '2023-09-26'),
(118, 'Miguel', 'Rodríguez', 'Silva', '1976-05-12', 'M', 'miguel.rodriguez118@example.com', '4430837819', 16, '2022-01-26'),
(119, 'Ana', 'García', 'Martínez', '1960-08-02', 'F', 'ana.garcia119@example.com', '5544461515', 7, '2022-02-26'),
(120, 'Sofía', 'Mendoza', 'Aguilar', '1967-01-06', 'F', 'sofia.mendoza120@example.com', '5509218890', 7, '2025-07-20');

-- Pólizas (400 registros)
INSERT INTO polizas (poliza_id, numero_poliza, cliente_id, producto_id, agente_id, fecha_inicio, fecha_fin, suma_asegurada, prima_anual, estatus) VALUES
(1, 'POL-2024-00001', 74, 1, 2, '2024-02-02', '2025-02-01', 250000.00, 3500.00, 'VENCIDA'),
(2, 'POL-2025-00002', 55, 3, 4, '2025-12-10', '2026-12-09', 300000.00, 13600.00, 'VIGENTE'),
(3, 'POL-2025-00003', 88, 2, 1, '2025-12-30', '2026-12-29', 400000.00, 11700.00, 'VIGENTE'),
(4, 'POL-2025-00004', 90, 7, 4, '2025-10-13', '2026-10-12', 3000000.00, 13500.00, 'VENCIDA'),
(5, 'POL-2026-00005', 50, 6, 7, '2026-08-14', '2027-08-13', 3000000.00, 11300.00, 'VIGENTE'),
(6, 'POL-2025-00006', 28, 1, 5, '2025-06-27', '2026-06-26', 300000.00, 3700.00, 'VENCIDA'),
(7, 'POL-2024-00007', 55, 2, 8, '2024-07-26', '2025-07-25', 600000.00, 15300.00, 'VENCIDA'),
(8, 'POL-2025-00008', 110, 2, 2, '2025-09-28', '2026-09-27', 250000.00, 9000.00, 'VENCIDA'),
(9, 'POL-2026-00009', 20, 2, 6, '2026-10-17', '2027-10-16', 400000.00, 11700.00, 'VIGENTE'),
(10, 'POL-2025-00010', 63, 4, 2, '2025-11-28', '2026-11-27', 3000000.00, 9993.90, 'VIGENTE'),
(11, 'POL-2025-00011', 90, 2, 3, '2025-10-08', '2026-10-07', 600000.00, 15300.00, 'VENCIDA'),
(12, 'POL-2025-00012', 109, 2, 2, '2025-07-21', '2026-07-20', 400000.00, 11700.00, 'VENCIDA'),
(13, 'POL-2025-00013', 100, 1, 2, '2025-06-26', '2026-06-25', 150000.00, 3100.00, 'VENCIDA'),
(14, 'POL-2026-00014', 59, 1, 2, '2026-04-07', '2027-04-06', 300000.00, 3700.00, 'VIGENTE'),
(15, 'POL-2024-00015', 55, 9, 1, '2024-10-05', '2025-10-04', 2000000.00, 10200.00, 'VENCIDA'),
(16, 'POL-2025-00016', 70, 4, 5, '2025-04-07', '2026-04-06', 1000000.00, 21373.22, 'VENCIDA'),
(17, 'POL-2025-00017', 115, 9, 2, '2025-09-07', '2026-09-06', 3000000.00, 14200.00, 'VENCIDA'),
(18, 'POL-2026-00018', 108, 1, 3, '2026-08-25', '2027-08-24', 250000.00, 3500.00, 'VIGENTE'),
(19, 'POL-2025-00019', 110, 2, 4, '2025-06-23', '2026-06-22', 600000.00, 15300.00, 'VENCIDA'),
(20, 'POL-2026-00020', 95, 8, 6, '2026-08-25', '2027-08-24', 500000.00, 3000.00, 'VIGENTE'),
(21, 'POL-2025-00021', 5, 6, 4, '2025-03-20', '2026-03-19', 1000000.00, 8100.00, 'VENCIDA'),
(22, 'POL-2026-00022', 48, 3, 3, '2026-10-31', '2027-10-30', 250000.00, 12500.00, 'VIGENTE'),
(23, 'POL-2024-00023', 9, 4, 5, '2024-08-07', '2025-08-06', 1500000.00, 10383.59, 'VENCIDA'),
(24, 'POL-2025-00024', 40, 3, 1, '2025-01-13', '2025-03-02', 400000.00, 15800.00, 'CANCELADA'),
(25, 'POL-2024-00025', 116, 1, 2, '2024-02-25', '2025-02-24', 200000.00, 3300.00, 'VENCIDA'),
(26, 'POL-2024-00026', 75, 2, 2, '2024-12-07', '2025-12-06', 200000.00, 8100.00, 'VENCIDA'),
(27, 'POL-2023-00027', 99, 6, 6, '2023-08-23', '2024-08-22', 3000000.00, 11300.00, 'VENCIDA'),
(28, 'POL-2025-00028', 110, 3, 3, '2025-11-15', '2026-11-14', 600000.00, 20200.00, 'VENCIDA'),
(29, 'POL-2026-00029', 98, 9, 4, '2026-03-03', '2027-03-02', 2000000.00, 10200.00, 'VIGENTE'),
(30, 'POL-2024-00030', 7, 1, 2, '2024-11-12', '2025-11-11', 300000.00, 3700.00, 'VENCIDA'),
(31, 'POL-2023-00031', 20, 2, 3, '2023-12-11', '2024-12-10', 200000.00, 8100.00, 'VENCIDA'),
(32, 'POL-2026-00032', 120, 2, 4, '2026-08-30', '2027-08-29', 600000.00, 15300.00, 'VIGENTE'),
(33, 'POL-2025-00033', 110, 3, 7, '2025-10-19', '2026-10-18', 600000.00, 20200.00, 'VENCIDA'),
(34, 'POL-2023-00034', 60, 9, 4, '2023-09-27', '2024-09-26', 500000.00, 4200.00, 'VENCIDA'),
(35, 'POL-2026-00035', 80, 1, 3, '2026-09-28', '2027-09-27', 250000.00, 3500.00, 'VIGENTE'),
(36, 'POL-2025-00036', 25, 9, 2, '2025-03-18', '2026-03-17', 2000000.00, 10200.00, 'VENCIDA'),
(37, 'POL-2026-00037', 26, 4, 4, '2026-02-25', '2026-09-01', 500000.00, 5059.37, 'CANCELADA'),
(38, 'POL-2026-00038', 61, 6, 2, '2026-08-15', '2027-08-14', 1000000.00, 8100.00, 'VIGENTE'),
(39, 'POL-2026-00039', 115, 6, 5, '2026-10-23', '2027-10-22', 3000000.00, 11300.00, 'VIGENTE'),
(40, 'POL-2023-00040', 60, 7, 2, '2023-07-19', '2023-11-15', 1000000.00, 10500.00, 'CANCELADA'),
(41, 'POL-2026-00041', 51, 6, 6, '2026-08-24', '2027-08-23', 3000000.00, 11300.00, 'VIGENTE'),
(42, 'POL-2025-00042', 53, 5, 4, '2025-11-14', '2026-11-13', 3000000.00, 8402.99, 'VENCIDA'),
(43, 'POL-2026-00043', 114, 5, 5, '2026-02-27', '2027-02-26', 2000000.00, 16421.26, 'VIGENTE'),
(44, 'POL-2024-00044', 6, 3, 7, '2024-09-28', '2025-09-27', 400000.00, 15800.00, 'VENCIDA'),
(45, 'POL-2026-00045', 41, 2, 6, '2026-03-11', '2027-03-10', 600000.00, 15300.00, 'VIGENTE'),
(46, 'POL-2026-00046', 24, 7, 7, '2026-03-10', '2027-03-09', 1000000.00, 10500.00, 'VIGENTE'),
(47, 'POL-2024-00047', 85, 1, 7, '2024-04-16', '2025-04-15', 250000.00, 3500.00, 'VENCIDA'),
(48, 'POL-2024-00048', 55, 8, 5, '2024-03-01', '2025-02-28', 1000000.00, 4500.00, 'VENCIDA'),
(49, 'POL-2026-00049', 47, 8, 2, '2026-04-20', '2027-04-19', 2000000.00, 7500.00, 'VIGENTE'),
(50, 'POL-2025-00050', 40, 2, 3, '2025-06-10', '2026-01-06', 300000.00, 9900.00, 'CANCELADA'),
(51, 'POL-2025-00051', 76, 8, 4, '2025-12-07', '2026-12-06', 1000000.00, 4500.00, 'VIGENTE'),
(52, 'POL-2024-00052', 14, 1, 1, '2024-11-09', '2025-11-08', 150000.00, 3100.00, 'VENCIDA'),
(53, 'POL-2024-00053', 112, 2, 2, '2024-05-23', '2025-05-22', 250000.00, 9000.00, 'VENCIDA'),
(54, 'POL-2025-00054', 95, 1, 1, '2025-03-26', '2025-06-10', 300000.00, 3700.00, 'CANCELADA'),
(55, 'POL-2026-00055', 67, 3, 1, '2026-10-08', '2027-10-07', 300000.00, 13600.00, 'VIGENTE'),
(56, 'POL-2023-00056', 51, 3, 2, '2023-12-22', '2024-12-21', 250000.00, 12500.00, 'VENCIDA'),
(57, 'POL-2026-00057', 87, 7, 3, '2026-01-11', '2027-01-10', 3000000.00, 13500.00, 'VIGENTE'),
(58, 'POL-2025-00058', 67, 9, 5, '2025-07-11', '2026-07-10', 2000000.00, 10200.00, 'VENCIDA'),
(59, 'POL-2023-00059', 60, 2, 1, '2023-04-07', '2024-04-06', 250000.00, 9000.00, 'VENCIDA'),
(60, 'POL-2023-00060', 77, 1, 2, '2023-05-19', '2024-05-18', 150000.00, 3100.00, 'VENCIDA'),
(61, 'POL-2026-00061', 115, 1, 2, '2026-04-24', '2027-04-23', 250000.00, 3500.00, 'VIGENTE'),
(62, 'POL-2025-00062', 90, 1, 2, '2025-03-04', '2025-08-07', 300000.00, 3700.00, 'CANCELADA'),
(63, 'POL-2023-00063', 14, 2, 3, '2023-11-02', '2024-11-01', 300000.00, 9900.00, 'VENCIDA'),
(64, 'POL-2025-00064', 85, 3, 6, '2025-10-09', '2026-10-08', 150000.00, 10300.00, 'VENCIDA'),
(65, 'POL-2024-00065', 95, 7, 4, '2024-03-17', '2025-03-16', 5000000.00, 16500.00, 'VENCIDA'),
(66, 'POL-2025-00066', 77, 3, 2, '2025-03-15', '2026-03-14', 900000.00, 26800.00, 'VENCIDA'),
(67, 'POL-2024-00067', 56, 1, 8, '2024-06-25', '2025-03-21', 200000.00, 3300.00, 'CANCELADA'),
(68, 'POL-2023-00068', 27, 2, 1, '2023-06-04', '2024-06-03', 250000.00, 9000.00, 'VENCIDA'),
(69, 'POL-2026-00069', 41, 3, 1, '2026-05-25', '2027-05-24', 400000.00, 15800.00, 'VIGENTE'),
(70, 'POL-2024-00070', 104, 2, 3, '2024-11-04', '2025-11-03', 200000.00, 8100.00, 'VENCIDA'),
(71, 'POL-2023-00071', 80, 2, 3, '2023-01-14', '2024-01-13', 250000.00, 9000.00, 'VENCIDA'),
(72, 'POL-2024-00072', 80, 6, 5, '2024-09-29', '2025-09-28', 3000000.00, 11300.00, 'VENCIDA'),
(73, 'POL-2025-00073', 17, 5, 1, '2025-08-17', '2026-08-16', 1500000.00, 24850.03, 'VENCIDA'),
(74, 'POL-2025-00074', 105, 3, 2, '2025-10-03', '2026-10-02', 200000.00, 11400.00, 'VENCIDA'),
(75, 'POL-2024-00075', 66, 2, 8, '2024-05-26', '2025-05-25', 250000.00, 9000.00, 'VENCIDA'),
(76, 'POL-2026-00076', 40, 9, 2, '2026-06-05', '2027-06-04', 1000000.00, 6200.00, 'VIGENTE'),
(77, 'POL-2024-00077', 42, 6, 4, '2024-01-23', '2025-01-22', 1000000.00, 8100.00, 'VENCIDA'),
(78, 'POL-2026-00078', 120, 3, 2, '2026-02-20', '2027-02-19', 600000.00, 20200.00, 'VIGENTE'),
(79, 'POL-2024-00079', 47, 9, 1, '2024-09-16', '2025-09-15', 3000000.00, 14200.00, 'VENCIDA'),
(80, 'POL-2026-00080', 66, 2, 3, '2026-01-18', '2027-01-17', 150000.00, 7200.00, 'VIGENTE'),
(81, 'POL-2024-00081', 48, 6, 1, '2024-07-26', '2025-07-25', 1000000.00, 8100.00, 'VENCIDA'),
(82, 'POL-2026-00082', 40, 2, 3, '2026-02-05', '2026-06-06', 200000.00, 8100.00, 'CANCELADA'),
(83, 'POL-2025-00083', 62, 2, 3, '2025-06-05', '2026-06-04', 250000.00, 9000.00, 'VENCIDA'),
(84, 'POL-2023-00084', 3, 2, 1, '2023-11-15', '2024-11-14', 400000.00, 11700.00, 'VENCIDA'),
(85, 'POL-2026-00085', 65, 5, 4, '2026-07-19', '2027-07-18', 3000000.00, 36675.06, 'VIGENTE'),
(86, 'POL-2026-00086', 120, 1, 7, '2026-10-14', '2027-10-13', 300000.00, 3700.00, 'VIGENTE'),
(87, 'POL-2024-00087', 60, 1, 4, '2024-08-22', '2025-08-21', 250000.00, 3500.00, 'VENCIDA'),
(88, 'POL-2026-00088', 84, 3, 6, '2026-04-30', '2027-04-29', 150000.00, 10300.00, 'VIGENTE'),
(89, 'POL-2026-00089', 34, 1, 2, '2026-04-04', '2027-04-03', 200000.00, 3300.00, 'VIGENTE'),
(90, 'POL-2026-00090', 120, 6, 7, '2026-09-13', '2027-09-12', 3000000.00, 11300.00, 'VIGENTE'),
(91, 'POL-2025-00091', 17, 4, 4, '2025-04-03', '2025-06-16', 1500000.00, 22448.06, 'CANCELADA'),
(92, 'POL-2026-00092', 92, 7, 4, '2026-01-21', '2027-01-20', 5000000.00, 16500.00, 'VIGENTE'),
(93, 'POL-2024-00093', 78, 4, 7, '2024-06-05', '2025-06-04', 1000000.00, 1930.47, 'VENCIDA'),
(94, 'POL-2025-00094', 40, 2, 4, '2025-01-17', '2026-01-16', 600000.00, 15300.00, 'VENCIDA'),
(95, 'POL-2025-00095', 82, 4, 1, '2025-09-15', '2026-09-14', 1000000.00, 3864.63, 'VENCIDA'),
(96, 'POL-2026-00096', 14, 7, 1, '2026-06-14', '2027-06-13', 5000000.00, 16500.00, 'VIGENTE'),
(97, 'POL-2024-00097', 102, 9, 2, '2024-10-22', '2025-10-21', 2000000.00, 10200.00, 'VENCIDA'),
(98, 'POL-2025-00098', 85, 2, 4, '2025-02-07', '2026-02-06', 150000.00, 7200.00, 'VENCIDA'),
(99, 'POL-2025-00099', 117, 3, 2, '2025-06-04', '2026-06-03', 600000.00, 20200.00, 'VENCIDA'),
(100, 'POL-2026-00100', 35, 6, 2, '2026-08-12', '2027-08-11', 1000000.00, 8100.00, 'VIGENTE'),
(101, 'POL-2024-00101', 117, 3, 5, '2024-09-26', '2025-09-25', 200000.00, 11400.00, 'VENCIDA'),
(102, 'POL-2026-00102', 55, 6, 4, '2026-08-23', '2027-08-22', 3000000.00, 11300.00, 'VIGENTE'),
(103, 'POL-2026-00103', 66, 1, 4, '2026-07-03', '2027-07-02', 150000.00, 3100.00, 'VIGENTE'),
(104, 'POL-2024-00104', 95, 4, 2, '2024-10-01', '2025-09-30', 2000000.00, 16415.83, 'VENCIDA'),
(105, 'POL-2023-00105', 53, 6, 2, '2023-04-11', '2024-04-10', 3000000.00, 11300.00, 'VENCIDA'),
(106, 'POL-2026-00106', 120, 9, 1, '2026-01-30', '2027-01-29', 2000000.00, 10200.00, 'VIGENTE'),
(107, 'POL-2023-00107', 60, 1, 4, '2023-08-08', '2024-08-07', 300000.00, 3700.00, 'VENCIDA'),
(108, 'POL-2024-00108', 21, 8, 2, '2024-08-03', '2025-08-02', 500000.00, 3000.00, 'VENCIDA'),
(109, 'POL-2025-00109', 50, 8, 4, '2025-11-10', '2026-11-09', 2000000.00, 7500.00, 'VENCIDA'),
(110, 'POL-2026-00110', 40, 3, 1, '2026-10-16', '2027-10-15', 200000.00, 11400.00, 'VIGENTE'),
(111, 'POL-2024-00111', 90, 8, 7, '2024-12-14', '2025-12-13', 2000000.00, 7500.00, 'VENCIDA'),
(112, 'POL-2024-00112', 54, 4, 2, '2024-07-24', '2025-07-23', 1000000.00, 2425.16, 'VENCIDA'),
(113, 'POL-2024-00113', 28, 7, 3, '2024-04-20', '2025-04-19', 10000000.00, 24000.00, 'VENCIDA'),
(114, 'POL-2023-00114', 25, 1, 2, '2023-02-26', '2023-08-31', 200000.00, 3300.00, 'CANCELADA'),
(115, 'POL-2025-00115', 90, 6, 4, '2025-12-23', '2026-12-22', 3000000.00, 11300.00, 'VIGENTE'),
(116, 'POL-2025-00116', 90, 7, 4, '2025-03-25', '2026-03-24', 3000000.00, 13500.00, 'VENCIDA'),
(117, 'POL-2024-00117', 40, 3, 2, '2024-09-08', '2025-09-07', 600000.00, 20200.00, 'VENCIDA'),
(118, 'POL-2025-00118', 65, 4, 1, '2025-09-20', '2026-09-19', 1500000.00, 17036.05, 'VENCIDA'),
(119, 'POL-2026-00119', 70, 3, 3, '2026-07-01', '2027-06-30', 400000.00, 15800.00, 'VIGENTE'),
(120, 'POL-2026-00120', 40, 4, 5, '2026-09-24', '2027-09-23', 1000000.00, 1724.50, 'VIGENTE'),
(121, 'POL-2023-00121', 38, 7, 2, '2023-12-20', '2024-12-19', 5000000.00, 16500.00, 'VENCIDA'),
(122, 'POL-2026-00122', 10, 5, 5, '2026-08-07', '2027-08-06', 500000.00, 2308.36, 'VIGENTE'),
(123, 'POL-2025-00123', 75, 6, 4, '2025-11-15', '2026-11-14', 3000000.00, 11300.00, 'VENCIDA'),
(124, 'POL-2024-00124', 79, 1, 2, '2024-02-23', '2025-02-22', 300000.00, 3700.00, 'VENCIDA'),
(125, 'POL-2026-00125', 18, 9, 3, '2026-03-05', '2027-03-04', 2000000.00, 10200.00, 'VIGENTE'),
(126, 'POL-2026-00126', 65, 2, 4, '2026-02-17', '2027-02-16', 600000.00, 15300.00, 'VIGENTE'),
(127, 'POL-2026-00127', 24, 8, 3, '2026-05-07', '2027-05-06', 2000000.00, 7500.00, 'VIGENTE'),
(128, 'POL-2023-00128', 20, 7, 7, '2023-03-15', '2024-03-14', 1000000.00, 10500.00, 'VENCIDA'),
(129, 'POL-2023-00129', 61, 4, 8, '2023-10-21', '2024-10-20', 3000000.00, 5322.99, 'VENCIDA'),
(130, 'POL-2026-00130', 6, 2, 4, '2026-01-20', '2027-01-19', 250000.00, 9000.00, 'VIGENTE'),
(131, 'POL-2026-00131', 65, 1, 7, '2026-03-09', '2027-03-08', 150000.00, 3100.00, 'VIGENTE'),
(132, 'POL-2024-00132', 25, 1, 4, '2024-03-21', '2025-03-20', 150000.00, 3100.00, 'VENCIDA'),
(133, 'POL-2026-00133', 60, 1, 4, '2026-03-18', '2027-03-17', 150000.00, 3100.00, 'VIGENTE'),
(134, 'POL-2023-00134', 20, 2, 2, '2023-06-26', '2024-06-25', 250000.00, 9000.00, 'VENCIDA'),
(135, 'POL-2025-00135', 35, 2, 4, '2025-12-19', '2026-12-18', 250000.00, 9000.00, 'VIGENTE'),
(136, 'POL-2026-00136', 76, 7, 4, '2026-03-12', '2027-03-11', 3000000.00, 13500.00, 'VIGENTE'),
(137, 'POL-2024-00137', 93, 9, 3, '2024-11-19', '2025-11-18', 2000000.00, 10200.00, 'VENCIDA'),
(138, 'POL-2026-00138', 51, 8, 3, '2026-04-01', '2027-03-31', 2000000.00, 7500.00, 'VIGENTE'),
(139, 'POL-2024-00139', 30, 6, 2, '2024-12-17', '2025-12-16', 3000000.00, 11300.00, 'VENCIDA'),
(140, 'POL-2024-00140', 103, 8, 6, '2024-09-30', '2025-09-29', 500000.00, 3000.00, 'VENCIDA'),
(141, 'POL-2025-00141', 45, 4, 6, '2025-10-20', '2026-10-19', 1500000.00, 1614.05, 'VENCIDA'),
(142, 'POL-2026-00142', 45, 1, 3, '2026-09-04', '2027-09-03', 200000.00, 3300.00, 'VIGENTE'),
(143, 'POL-2026-00143', 44, 4, 2, '2026-10-11', '2027-10-10', 3000000.00, 2880.10, 'VIGENTE'),
(144, 'POL-2024-00144', 23, 4, 1, '2024-04-27', '2025-04-26', 1500000.00, 2264.90, 'VENCIDA'),
(145, 'POL-2025-00145', 65, 2, 1, '2025-10-04', '2026-05-19', 300000.00, 9900.00, 'CANCELADA'),
(146, 'POL-2026-00146', 84, 6, 3, '2026-01-01', '2026-12-31', 1000000.00, 8100.00, 'VIGENTE'),
(147, 'POL-2025-00147', 59, 5, 2, '2025-07-15', '2026-07-14', 1500000.00, 5625.72, 'VENCIDA'),
(148, 'POL-2026-00148', 35, 3, 4, '2026-06-09', '2027-06-08', 300000.00, 13600.00, 'VIGENTE'),
(149, 'POL-2026-00149', 47, 1, 4, '2026-02-10', '2027-02-09', 300000.00, 3700.00, 'VIGENTE'),
(150, 'POL-2025-00150', 70, 9, 5, '2025-01-09', '2026-01-08', 1000000.00, 6200.00, 'VENCIDA'),
(151, 'POL-2025-00151', 47, 4, 6, '2025-03-10', '2026-03-09', 2000000.00, 2280.62, 'VENCIDA'),
(152, 'POL-2023-00152', 19, 5, 4, '2023-10-07', '2024-10-06', 1000000.00, 9508.99, 'VENCIDA'),
(153, 'POL-2025-00153', 60, 1, 7, '2025-03-30', '2026-03-29', 250000.00, 3500.00, 'VENCIDA'),
(154, 'POL-2026-00154', 45, 7, 1, '2026-02-01', '2027-01-31', 3000000.00, 13500.00, 'VIGENTE'),
(155, 'POL-2023-00155', 20, 1, 8, '2023-12-15', '2024-12-14', 250000.00, 3500.00, 'VENCIDA'),
(156, 'POL-2024-00156', 66, 8, 2, '2024-12-24', '2025-03-12', 1000000.00, 4500.00, 'CANCELADA'),
(157, 'POL-2026-00157', 92, 1, 5, '2026-02-02', '2027-02-01', 150000.00, 3100.00, 'VIGENTE'),
(158, 'POL-2025-00158', 46, 2, 4, '2025-01-14', '2026-01-13', 150000.00, 7200.00, 'VENCIDA'),
(159, 'POL-2026-00159', 75, 2, 6, '2026-09-26', '2027-09-25', 200000.00, 8100.00, 'VIGENTE'),
(160, 'POL-2024-00160', 32, 1, 2, '2024-05-20', '2025-05-19', 250000.00, 3500.00, 'VENCIDA'),
(161, 'POL-2024-00161', 10, 2, 4, '2024-08-29', '2025-08-28', 300000.00, 9900.00, 'VENCIDA'),
(162, 'POL-2025-00162', 10, 7, 4, '2025-12-15', '2026-12-14', 1000000.00, 10500.00, 'VIGENTE'),
(163, 'POL-2026-00163', 66, 2, 4, '2026-10-25', '2027-10-24', 200000.00, 8100.00, 'VIGENTE'),
(164, 'POL-2026-00164', 114, 6, 7, '2026-10-12', '2027-10-11', 1000000.00, 8100.00, 'VIGENTE'),
(165, 'POL-2023-00165', 54, 1, 1, '2023-02-26', '2024-02-25', 300000.00, 3700.00, 'VENCIDA'),
(166, 'POL-2025-00166', 7, 7, 6, '2025-03-08', '2025-10-12', 10000000.00, 24000.00, 'CANCELADA'),
(167, 'POL-2024-00167', 89, 7, 7, '2024-03-07', '2025-03-06', 5000000.00, 16500.00, 'VENCIDA'),
(168, 'POL-2024-00168', 58, 9, 8, '2024-05-14', '2025-05-13', 1000000.00, 6200.00, 'VENCIDA'),
(169, 'POL-2025-00169', 120, 2, 5, '2025-10-17', '2026-10-16', 300000.00, 9900.00, 'VENCIDA'),
(170, 'POL-2023-00170', 113, 2, 4, '2023-05-09', '2024-05-08', 250000.00, 9000.00, 'VENCIDA'),
(171, 'POL-2025-00171', 65, 6, 4, '2025-10-22', '2026-10-21', 1000000.00, 8100.00, 'VENCIDA'),
(172, 'POL-2023-00172', 105, 2, 3, '2023-01-12', '2024-01-11', 250000.00, 9000.00, 'VENCIDA'),
(173, 'POL-2023-00173', 100, 9, 4, '2023-12-28', '2024-12-27', 1000000.00, 6200.00, 'VENCIDA'),
(174, 'POL-2023-00174', 73, 6, 2, '2023-08-28', '2024-08-27', 1000000.00, 8100.00, 'VENCIDA'),
(175, 'POL-2024-00175', 115, 3, 2, '2024-06-11', '2025-06-10', 600000.00, 20200.00, 'VENCIDA'),
(176, 'POL-2025-00176', 109, 1, 4, '2025-09-21', '2026-09-20', 200000.00, 3300.00, 'VENCIDA'),
(177, 'POL-2023-00177', 15, 1, 5, '2023-06-29', '2024-06-28', 200000.00, 3300.00, 'VENCIDA'),
(178, 'POL-2023-00178', 5, 6, 7, '2023-09-13', '2024-09-12', 3000000.00, 11300.00, 'VENCIDA'),
(179, 'POL-2024-00179', 105, 6, 2, '2024-01-19', '2025-01-18', 1000000.00, 8100.00, 'VENCIDA'),
(180, 'POL-2026-00180', 9, 4, 2, '2026-05-22', '2027-05-21', 1000000.00, 8410.63, 'VIGENTE'),
(181, 'POL-2025-00181', 14, 8, 2, '2025-09-17', '2026-09-16', 500000.00, 3000.00, 'VENCIDA'),
(182, 'POL-2023-00182', 81, 4, 6, '2023-11-27', '2024-11-26', 2000000.00, 7219.95, 'VENCIDA'),
(183, 'POL-2026-00183', 35, 7, 4, '2026-04-25', '2027-04-24', 3000000.00, 13500.00, 'VIGENTE'),
(184, 'POL-2025-00184', 7, 3, 7, '2025-01-05', '2026-01-04', 250000.00, 12500.00, 'VENCIDA'),
(185, 'POL-2024-00185', 30, 3, 2, '2024-12-07', '2025-12-06', 250000.00, 12500.00, 'VENCIDA'),
(186, 'POL-2026-00186', 63, 1, 2, '2026-07-17', '2027-07-16', 200000.00, 3300.00, 'VIGENTE'),
(187, 'POL-2025-00187', 65, 7, 7, '2025-11-15', '2026-11-14', 1000000.00, 10500.00, 'VENCIDA'),
(188, 'POL-2025-00188', 117, 2, 4, '2025-01-31', '2026-01-30', 400000.00, 11700.00, 'VENCIDA'),
(189, 'POL-2025-00189', 40, 4, 4, '2025-01-30', '2026-01-29', 1000000.00, 1667.31, 'VENCIDA'),
(190, 'POL-2024-00190', 115, 1, 2, '2024-03-08', '2025-03-07', 200000.00, 3300.00, 'VENCIDA'),
(191, 'POL-2024-00191', 23, 2, 5, '2024-02-27', '2025-02-26', 250000.00, 9000.00, 'VENCIDA'),
(192, 'POL-2024-00192', 110, 4, 8, '2024-07-23', '2025-07-22', 500000.00, 10017.25, 'VENCIDA'),
(193, 'POL-2026-00193', 19, 6, 4, '2026-09-18', '2027-09-17', 3000000.00, 11300.00, 'VIGENTE'),
(194, 'POL-2026-00194', 5, 6, 3, '2026-03-02', '2027-03-01', 1000000.00, 8100.00, 'VIGENTE'),
(195, 'POL-2024-00195', 40, 8, 7, '2024-11-08', '2025-11-07', 500000.00, 3000.00, 'VENCIDA'),
(196, 'POL-2024-00196', 70, 7, 4, '2024-12-29', '2025-12-28', 1000000.00, 10500.00, 'VENCIDA'),
(197, 'POL-2025-00197', 15, 2, 1, '2025-08-16', '2026-08-15', 150000.00, 7200.00, 'VENCIDA'),
(198, 'POL-2025-00198', 35, 3, 5, '2025-12-11', '2026-12-10', 250000.00, 12500.00, 'VIGENTE'),
(199, 'POL-2024-00199', 12, 6, 4, '2024-09-05', '2025-09-04', 1000000.00, 8100.00, 'VENCIDA'),
(200, 'POL-2025-00200', 30, 9, 4, '2025-01-01', '2025-12-31', 3000000.00, 14200.00, 'VENCIDA'),
(201, 'POL-2025-00201', 104, 8, 6, '2025-12-26', '2026-03-29', 1000000.00, 4500.00, 'CANCELADA'),
(202, 'POL-2024-00202', 13, 2, 8, '2024-12-11', '2025-12-10', 600000.00, 15300.00, 'VENCIDA'),
(203, 'POL-2025-00203', 80, 7, 6, '2025-01-04', '2026-01-03', 1000000.00, 10500.00, 'VENCIDA'),
(204, 'POL-2023-00204', 14, 4, 1, '2023-10-16', '2024-10-15', 500000.00, 1293.54, 'VENCIDA'),
(205, 'POL-2025-00205', 101, 3, 6, '2025-05-22', '2026-05-21', 200000.00, 11400.00, 'VENCIDA'),
(206, 'POL-2023-00206', 95, 5, 2, '2023-01-14', '2024-01-13', 1500000.00, 11046.82, 'VENCIDA'),
(207, 'POL-2025-00207', 61, 6, 2, '2025-09-14', '2026-09-13', 3000000.00, 11300.00, 'VENCIDA'),
(208, 'POL-2026-00208', 73, 7, 3, '2026-04-30', '2027-04-29', 1000000.00, 10500.00, 'VIGENTE'),
(209, 'POL-2026-00209', 54, 9, 2, '2026-07-03', '2027-07-02', 1000000.00, 6200.00, 'VIGENTE'),
(210, 'POL-2023-00210', 81, 2, 2, '2023-07-03', '2024-07-02', 200000.00, 8100.00, 'VENCIDA'),
(211, 'POL-2025-00211', 118, 6, 4, '2025-10-05', '2026-10-04', 1000000.00, 8100.00, 'VENCIDA'),
(212, 'POL-2026-00212', 100, 4, 2, '2026-08-21', '2027-08-20', 3000000.00, 3174.98, 'VIGENTE'),
(213, 'POL-2026-00213', 110, 7, 1, '2026-07-02', '2027-07-01', 3000000.00, 13500.00, 'VIGENTE'),
(214, 'POL-2025-00214', 117, 8, 3, '2025-01-04', '2026-01-03', 2000000.00, 7500.00, 'VENCIDA'),
(215, 'POL-2024-00215', 56, 7, 1, '2024-10-22', '2025-10-21', 1000000.00, 10500.00, 'VENCIDA'),
(216, 'POL-2024-00216', 105, 9, 8, '2024-02-16', '2025-02-15', 5000000.00, 22200.00, 'VENCIDA'),
(217, 'POL-2024-00217', 68, 2, 4, '2024-07-02', '2025-07-01', 300000.00, 9900.00, 'VENCIDA'),
(218, 'POL-2024-00218', 105, 1, 4, '2024-06-16', '2025-06-15', 150000.00, 3100.00, 'VENCIDA'),
(219, 'POL-2025-00219', 100, 7, 4, '2025-09-08', '2026-09-07', 5000000.00, 16500.00, 'VENCIDA'),
(220, 'POL-2025-00220', 70, 6, 4, '2025-07-07', '2026-07-06', 3000000.00, 11300.00, 'VENCIDA'),
(221, 'POL-2024-00221', 61, 1, 2, '2024-08-24', '2025-08-23', 300000.00, 3700.00, 'VENCIDA'),
(222, 'POL-2026-00222', 30, 4, 2, '2026-06-27', '2027-06-26', 3000000.00, 3527.97, 'VIGENTE'),
(223, 'POL-2025-00223', 85, 1, 5, '2025-07-24', '2026-07-23', 300000.00, 3700.00, 'VENCIDA'),
(224, 'POL-2024-00224', 105, 3, 1, '2024-01-08', '2025-01-07', 200000.00, 11400.00, 'VENCIDA'),
(225, 'POL-2023-00225', 25, 8, 8, '2023-09-21', '2024-09-20', 1000000.00, 4500.00, 'VENCIDA'),
(226, 'POL-2025-00226', 45, 6, 3, '2025-12-09', '2026-12-08', 1000000.00, 8100.00, 'VIGENTE'),
(227, 'POL-2026-00227', 95, 9, 1, '2026-04-13', '2027-04-12', 3000000.00, 14200.00, 'VIGENTE'),
(228, 'POL-2023-00228', 15, 4, 7, '2023-10-25', '2024-10-24', 3000000.00, 12213.70, 'VENCIDA'),
(229, 'POL-2026-00229', 89, 8, 7, '2026-08-17', '2027-08-16', 1000000.00, 4500.00, 'VIGENTE'),
(230, 'POL-2024-00230', 108, 2, 4, '2024-11-04', '2025-11-03', 200000.00, 8100.00, 'VENCIDA'),
(231, 'POL-2024-00231', 49, 2, 2, '2024-12-28', '2025-12-27', 300000.00, 9900.00, 'VENCIDA'),
(232, 'POL-2025-00232', 14, 4, 2, '2025-02-14', '2026-02-13', 2000000.00, 2911.10, 'VENCIDA'),
(233, 'POL-2026-00233', 100, 9, 2, '2026-07-10', '2027-07-09', 500000.00, 4200.00, 'VIGENTE'),
(234, 'POL-2026-00234', 65, 2, 6, '2026-08-07', '2027-08-06', 200000.00, 8100.00, 'VIGENTE'),
(235, 'POL-2023-00235', 28, 1, 2, '2023-10-02', '2024-10-01', 250000.00, 3500.00, 'VENCIDA'),
(236, 'POL-2026-00236', 65, 2, 4, '2026-08-26', '2027-08-25', 600000.00, 15300.00, 'VIGENTE'),
(237, 'POL-2025-00237', 30, 4, 1, '2025-01-15', '2026-01-14', 2000000.00, 2495.69, 'VENCIDA'),
(238, 'POL-2025-00238', 66, 1, 3, '2025-09-18', '2026-09-17', 250000.00, 3500.00, 'VENCIDA'),
(239, 'POL-2024-00239', 28, 8, 1, '2024-07-02', '2025-07-01', 1000000.00, 4500.00, 'VENCIDA'),
(240, 'POL-2025-00240', 70, 6, 2, '2025-09-20', '2026-09-19', 1000000.00, 8100.00, 'VENCIDA'),
(241, 'POL-2025-00241', 25, 8, 6, '2025-03-31', '2026-03-30', 1000000.00, 4500.00, 'VENCIDA'),
(242, 'POL-2024-00242', 101, 3, 8, '2024-06-30', '2025-06-29', 900000.00, 26800.00, 'VENCIDA'),
(243, 'POL-2023-00243', 80, 8, 4, '2023-03-02', '2024-03-01', 2000000.00, 7500.00, 'VENCIDA'),
(244, 'POL-2023-00244', 110, 3, 3, '2023-11-26', '2024-11-25', 250000.00, 12500.00, 'VENCIDA'),
(245, 'POL-2024-00245', 117, 2, 6, '2024-03-10', '2025-03-09', 600000.00, 15300.00, 'VENCIDA'),
(246, 'POL-2023-00246', 49, 8, 1, '2023-12-27', '2024-12-26', 1000000.00, 4500.00, 'VENCIDA'),
(247, 'POL-2024-00247', 20, 5, 7, '2024-10-06', '2025-10-05', 1500000.00, 9253.05, 'VENCIDA'),
(248, 'POL-2025-00248', 93, 9, 5, '2025-01-12', '2026-01-11', 1000000.00, 6200.00, 'VENCIDA'),
(249, 'POL-2026-00249', 44, 2, 3, '2026-08-26', '2027-08-25', 200000.00, 8100.00, 'VIGENTE'),
(250, 'POL-2025-00250', 55, 6, 4, '2025-09-18', '2026-09-17', 1000000.00, 8100.00, 'VENCIDA'),
(251, 'POL-2025-00251', 56, 7, 4, '2025-05-07', '2026-05-06', 3000000.00, 13500.00, 'VENCIDA'),
(252, 'POL-2025-00252', 85, 7, 4, '2025-04-14', '2026-04-13', 3000000.00, 13500.00, 'VENCIDA'),
(253, 'POL-2023-00253', 60, 6, 2, '2023-03-05', '2024-03-04', 3000000.00, 11300.00, 'VENCIDA'),
(254, 'POL-2025-00254', 27, 1, 6, '2025-04-23', '2026-04-22', 200000.00, 3300.00, 'VENCIDA'),
(255, 'POL-2026-00255', 82, 1, 2, '2026-03-09', '2027-03-08', 150000.00, 3100.00, 'VIGENTE'),
(256, 'POL-2024-00256', 43, 3, 2, '2024-07-09', '2025-07-08', 400000.00, 15800.00, 'VENCIDA'),
(257, 'POL-2025-00257', 70, 6, 2, '2025-08-03', '2026-08-02', 3000000.00, 11300.00, 'VENCIDA'),
(258, 'POL-2025-00258', 7, 1, 2, '2025-05-24', '2026-05-23', 250000.00, 3500.00, 'VENCIDA'),
(259, 'POL-2026-00259', 108, 8, 3, '2026-05-30', '2027-05-29', 1000000.00, 4500.00, 'VIGENTE'),
(260, 'POL-2025-00260', 50, 3, 2, '2025-10-20', '2026-10-19', 250000.00, 12500.00, 'VENCIDA'),
(261, 'POL-2024-00261', 59, 6, 7, '2024-07-01', '2025-06-30', 1000000.00, 8100.00, 'VENCIDA'),
(262, 'POL-2024-00262', 50, 7, 1, '2024-12-10', '2025-12-09', 5000000.00, 16500.00, 'VENCIDA'),
(263, 'POL-2025-00263', 17, 4, 1, '2025-04-11', '2026-04-10', 3000000.00, 44096.12, 'VENCIDA'),
(264, 'POL-2023-00264', 30, 9, 6, '2023-06-03', '2024-06-02', 1000000.00, 6200.00, 'VENCIDA'),
(265, 'POL-2023-00265', 61, 2, 1, '2023-09-07', '2024-09-06', 250000.00, 9000.00, 'VENCIDA'),
(266, 'POL-2026-00266', 8, 7, 2, '2026-04-05', '2027-04-04', 5000000.00, 16500.00, 'VIGENTE'),
(267, 'POL-2023-00267', 50, 3, 7, '2023-08-21', '2024-08-20', 200000.00, 11400.00, 'VENCIDA'),
(268, 'POL-2026-00268', 42, 3, 5, '2026-07-21', '2027-07-20', 600000.00, 20200.00, 'VIGENTE'),
(269, 'POL-2025-00269', 102, 2, 4, '2025-01-31', '2026-01-30', 250000.00, 9000.00, 'VENCIDA'),
(270, 'POL-2023-00270', 80, 4, 2, '2023-02-08', '2024-02-07', 1000000.00, 10709.21, 'VENCIDA'),
(271, 'POL-2026-00271', 115, 1, 1, '2026-06-19', '2027-06-18', 150000.00, 3100.00, 'VIGENTE'),
(272, 'POL-2026-00272', 21, 1, 5, '2026-06-19', '2027-06-18', 250000.00, 3500.00, 'VIGENTE'),
(273, 'POL-2026-00273', 8, 2, 7, '2026-04-05', '2027-04-04', 300000.00, 9900.00, 'VIGENTE'),
(274, 'POL-2026-00274', 44, 8, 2, '2026-09-06', '2027-09-05', 1000000.00, 4500.00, 'VIGENTE'),
(275, 'POL-2023-00275', 5, 9, 1, '2023-02-06', '2024-02-05', 2000000.00, 10200.00, 'VENCIDA'),
(276, 'POL-2025-00276', 63, 3, 2, '2025-08-22', '2026-08-21', 600000.00, 20200.00, 'VENCIDA'),
(277, 'POL-2024-00277', 19, 3, 3, '2024-07-31', '2025-07-30', 300000.00, 13600.00, 'VENCIDA'),
(278, 'POL-2023-00278', 50, 7, 1, '2023-03-07', '2024-03-06', 5000000.00, 16500.00, 'VENCIDA'),
(279, 'POL-2023-00279', 89, 2, 2, '2023-03-29', '2024-03-28', 600000.00, 15300.00, 'VENCIDA'),
(280, 'POL-2024-00280', 85, 7, 6, '2024-11-16', '2025-11-15', 5000000.00, 16500.00, 'VENCIDA'),
(281, 'POL-2025-00281', 30, 9, 2, '2025-02-27', '2026-02-26', 500000.00, 4200.00, 'VENCIDA'),
(282, 'POL-2026-00282', 70, 9, 1, '2026-05-10', '2027-05-09', 1000000.00, 6200.00, 'VIGENTE'),
(283, 'POL-2023-00283', 70, 7, 4, '2023-08-10', '2024-08-09', 3000000.00, 13500.00, 'VENCIDA'),
(284, 'POL-2025-00284', 29, 6, 2, '2025-03-13', '2026-03-12', 1000000.00, 8100.00, 'VENCIDA'),
(285, 'POL-2026-00285', 120, 2, 2, '2026-05-25', '2027-05-24', 200000.00, 8100.00, 'VIGENTE'),
(286, 'POL-2023-00286', 80, 4, 2, '2023-07-04', '2024-07-03', 1500000.00, 17036.05, 'VENCIDA'),
(287, 'POL-2025-00287', 90, 4, 6, '2025-10-08', '2026-10-07', 500000.00, 7260.14, 'VENCIDA'),
(288, 'POL-2024-00288', 85, 2, 4, '2024-08-23', '2025-08-22', 300000.00, 9900.00, 'VENCIDA'),
(289, 'POL-2024-00289', 59, 2, 7, '2024-06-20', '2025-06-19', 150000.00, 7200.00, 'VENCIDA'),
(290, 'POL-2026-00290', 109, 1, 3, '2026-06-02', '2027-06-01', 150000.00, 3100.00, 'VIGENTE'),
(291, 'POL-2026-00291', 110, 3, 2, '2026-05-12', '2027-05-11', 400000.00, 15800.00, 'VIGENTE'),
(292, 'POL-2023-00292', 6, 8, 4, '2023-05-28', '2024-05-27', 1000000.00, 4500.00, 'VENCIDA'),
(293, 'POL-2023-00293', 115, 5, 8, '2023-11-16', '2024-11-15', 3000000.00, 6075.47, 'VENCIDA'),
(294, 'POL-2024-00294', 105, 8, 1, '2024-05-20', '2025-05-19', 500000.00, 3000.00, 'VENCIDA'),
(295, 'POL-2023-00295', 83, 2, 1, '2023-06-18', '2024-06-17', 400000.00, 11700.00, 'VENCIDA'),
(296, 'POL-2024-00296', 78, 1, 6, '2024-08-06', '2025-08-05', 250000.00, 3500.00, 'VENCIDA'),
(297, 'POL-2024-00297', 15, 6, 3, '2024-10-25', '2025-10-24', 1000000.00, 8100.00, 'VENCIDA'),
(298, 'POL-2026-00298', 7, 7, 2, '2026-08-02', '2027-08-01', 5000000.00, 16500.00, 'VIGENTE'),
(299, 'POL-2024-00299', 45, 2, 4, '2024-08-08', '2025-08-07', 300000.00, 9900.00, 'VENCIDA'),
(300, 'POL-2024-00300', 80, 4, 2, '2024-09-16', '2025-09-15', 3000000.00, 36275.06, 'VENCIDA'),
(301, 'POL-2026-00301', 56, 1, 1, '2026-10-09', '2027-10-08', 300000.00, 3700.00, 'VIGENTE'),
(302, 'POL-2026-00302', 115, 6, 4, '2026-10-11', '2027-10-10', 3000000.00, 11300.00, 'VIGENTE'),
(303, 'POL-2024-00303', 45, 8, 5, '2024-10-13', '2025-10-12', 2000000.00, 7500.00, 'VENCIDA'),
(304, 'POL-2025-00304', 95, 6, 4, '2025-03-29', '2026-03-28', 1000000.00, 8100.00, 'VENCIDA'),
(305, 'POL-2025-00305', 25, 8, 2, '2025-12-21', '2026-06-11', 2000000.00, 7500.00, 'CANCELADA'),
(306, 'POL-2025-00306', 86, 2, 4, '2025-10-24', '2026-10-23', 400000.00, 11700.00, 'VENCIDA'),
(307, 'POL-2023-00307', 50, 1, 7, '2023-01-14', '2024-01-13', 200000.00, 3300.00, 'VENCIDA'),
(308, 'POL-2025-00308', 74, 1, 6, '2025-03-14', '2026-03-13', 250000.00, 3500.00, 'VENCIDA'),
(309, 'POL-2023-00309', 111, 7, 4, '2023-12-03', '2024-12-02', 5000000.00, 16500.00, 'VENCIDA'),
(310, 'POL-2026-00310', 72, 2, 4, '2026-01-10', '2027-01-09', 600000.00, 15300.00, 'VIGENTE'),
(311, 'POL-2026-00311', 25, 9, 6, '2026-09-18', '2027-09-17', 1000000.00, 6200.00, 'VIGENTE'),
(312, 'POL-2023-00312', 5, 4, 7, '2023-03-20', '2024-03-19', 3000000.00, 11653.27, 'VENCIDA'),
(313, 'POL-2026-00313', 110, 2, 4, '2026-01-17', '2027-01-16', 200000.00, 8100.00, 'VIGENTE'),
(314, 'POL-2025-00314', 110, 2, 2, '2025-11-18', '2026-11-17', 150000.00, 7200.00, 'VENCIDA'),
(315, 'POL-2024-00315', 19, 6, 2, '2024-05-09', '2025-05-08', 3000000.00, 11300.00, 'VENCIDA'),
(316, 'POL-2023-00316', 34, 2, 1, '2023-07-28', '2024-07-27', 150000.00, 7200.00, 'VENCIDA'),
(317, 'POL-2025-00317', 85, 8, 3, '2025-12-23', '2026-12-22', 1000000.00, 4500.00, 'VIGENTE'),
(318, 'POL-2024-00318', 70, 7, 7, '2024-12-10', '2025-12-09', 1000000.00, 10500.00, 'VENCIDA'),
(319, 'POL-2026-00319', 40, 1, 2, '2026-01-25', '2027-01-24', 150000.00, 3100.00, 'VIGENTE'),
(320, 'POL-2026-00320', 63, 2, 2, '2026-10-04', '2027-10-03', 200000.00, 8100.00, 'VIGENTE'),
(321, 'POL-2026-00321', 65, 6, 4, '2026-05-13', '2027-05-12', 3000000.00, 11300.00, 'VIGENTE'),
(322, 'POL-2023-00322', 20, 4, 2, '2023-09-01', '2024-08-31', 500000.00, 3261.71, 'VENCIDA'),
(323, 'POL-2025-00323', 95, 2, 4, '2025-12-14', '2026-12-13', 200000.00, 8100.00, 'VIGENTE'),
(324, 'POL-2025-00324', 82, 9, 2, '2025-10-04', '2026-10-03', 500000.00, 4200.00, 'VENCIDA'),
(325, 'POL-2026-00325', 43, 5, 6, '2026-10-31', '2027-10-30', 500000.00, 3884.35, 'VIGENTE'),
(326, 'POL-2025-00326', 25, 4, 4, '2025-10-24', '2025-12-14', 1500000.00, 3976.14, 'CANCELADA'),
(327, 'POL-2025-00327', 32, 3, 2, '2025-04-20', '2026-04-19', 250000.00, 12500.00, 'VENCIDA'),
(328, 'POL-2026-00328', 80, 3, 5, '2026-08-14', '2027-08-13', 250000.00, 12500.00, 'VIGENTE'),
(329, 'POL-2025-00329', 105, 2, 2, '2025-05-16', '2026-05-15', 600000.00, 15300.00, 'VENCIDA'),
(330, 'POL-2023-00330', 118, 4, 3, '2023-02-09', '2024-02-08', 1500000.00, 6700.95, 'VENCIDA'),
(331, 'POL-2025-00331', 45, 6, 2, '2025-06-27', '2026-06-26', 1000000.00, 8100.00, 'VENCIDA'),
(332, 'POL-2026-00332', 68, 1, 5, '2026-07-04', '2027-07-03', 250000.00, 3500.00, 'VIGENTE'),
(333, 'POL-2026-00333', 70, 1, 5, '2026-04-26', '2027-04-25', 150000.00, 3100.00, 'VIGENTE'),
(334, 'POL-2026-00334', 84, 8, 6, '2026-07-04', '2027-07-03', 2000000.00, 7500.00, 'VIGENTE'),
(335, 'POL-2024-00335', 50, 2, 1, '2024-10-19', '2025-10-18', 300000.00, 9900.00, 'VENCIDA'),
(336, 'POL-2025-00336', 16, 8, 4, '2025-05-10', '2026-05-09', 500000.00, 3000.00, 'VENCIDA'),
(337, 'POL-2026-00337', 71, 8, 4, '2026-06-05', '2027-06-04', 1000000.00, 4500.00, 'VIGENTE'),
(338, 'POL-2025-00338', 71, 1, 6, '2025-07-18', '2026-07-17', 300000.00, 3700.00, 'VENCIDA'),
(339, 'POL-2026-00339', 47, 9, 4, '2026-02-17', '2027-02-16', 3000000.00, 14200.00, 'VIGENTE'),
(340, 'POL-2026-00340', 70, 1, 2, '2026-01-17', '2027-01-16', 200000.00, 3300.00, 'VIGENTE'),
(341, 'POL-2023-00341', 15, 6, 2, '2023-08-17', '2024-08-16', 3000000.00, 11300.00, 'VENCIDA'),
(342, 'POL-2026-00342', 88, 1, 4, '2026-02-24', '2027-02-23', 250000.00, 3500.00, 'VIGENTE'),
(343, 'POL-2024-00343', 110, 2, 2, '2024-07-20', '2025-07-19', 200000.00, 8100.00, 'VENCIDA'),
(344, 'POL-2025-00344', 4, 9, 2, '2025-12-05', '2026-12-04', 5000000.00, 22200.00, 'VIGENTE'),
(345, 'POL-2026-00345', 12, 2, 3, '2026-05-16', '2027-05-15', 300000.00, 9900.00, 'VIGENTE'),
(346, 'POL-2024-00346', 6, 3, 2, '2024-05-07', '2025-05-06', 300000.00, 13600.00, 'VENCIDA'),
(347, 'POL-2024-00347', 48, 1, 6, '2024-10-04', '2025-10-03', 200000.00, 3300.00, 'VENCIDA'),
(348, 'POL-2026-00348', 99, 7, 5, '2026-07-08', '2027-07-07', 3000000.00, 13500.00, 'VIGENTE'),
(349, 'POL-2026-00349', 44, 1, 1, '2026-03-12', '2027-03-11', 250000.00, 3500.00, 'VIGENTE'),
(350, 'POL-2025-00350', 5, 2, 3, '2025-10-23', '2026-10-22', 200000.00, 8100.00, 'VENCIDA'),
(351, 'POL-2025-00351', 52, 6, 5, '2025-11-17', '2026-11-16', 1000000.00, 8100.00, 'VENCIDA'),
(352, 'POL-2024-00352', 108, 1, 1, '2024-12-25', '2025-12-24', 200000.00, 3300.00, 'VENCIDA'),
(353, 'POL-2025-00353', 20, 6, 2, '2025-03-29', '2026-03-28', 3000000.00, 11300.00, 'VENCIDA'),
(354, 'POL-2025-00354', 117, 4, 5, '2025-05-31', '2026-05-30', 2000000.00, 2618.65, 'VENCIDA'),
(355, 'POL-2025-00355', 67, 7, 4, '2025-08-09', '2026-08-08', 1000000.00, 10500.00, 'VENCIDA'),
(356, 'POL-2026-00356', 15, 6, 7, '2026-03-05', '2027-03-04', 1000000.00, 8100.00, 'VIGENTE'),
(357, 'POL-2024-00357', 27, 1, 3, '2024-11-27', '2025-11-26', 150000.00, 3100.00, 'VENCIDA'),
(358, 'POL-2026-00358', 16, 2, 5, '2026-09-14', '2027-09-13', 400000.00, 11700.00, 'VIGENTE'),
(359, 'POL-2026-00359', 44, 3, 1, '2026-04-29', '2027-04-28', 600000.00, 20200.00, 'VIGENTE'),
(360, 'POL-2025-00360', 108, 2, 4, '2025-10-23', '2026-10-22', 250000.00, 9000.00, 'VENCIDA'),
(361, 'POL-2023-00361', 5, 9, 6, '2023-01-21', '2024-01-20', 5000000.00, 22200.00, 'VENCIDA'),
(362, 'POL-2025-00362', 32, 6, 4, '2025-06-11', '2026-06-10', 3000000.00, 11300.00, 'VENCIDA'),
(363, 'POL-2026-00363', 108, 2, 6, '2026-09-29', '2027-09-28', 200000.00, 8100.00, 'VIGENTE'),
(364, 'POL-2024-00364', 95, 2, 1, '2024-05-14', '2025-05-13', 300000.00, 9900.00, 'VENCIDA'),
(365, 'POL-2026-00365', 60, 2, 7, '2026-04-06', '2027-04-05', 150000.00, 7200.00, 'VIGENTE'),
(366, 'POL-2025-00366', 25, 1, 6, '2025-01-11', '2026-01-10', 150000.00, 3100.00, 'VENCIDA'),
(367, 'POL-2026-00367', 103, 3, 6, '2026-02-24', '2027-02-23', 900000.00, 26800.00, 'VIGENTE'),
(368, 'POL-2026-00368', 65, 6, 4, '2026-09-27', '2027-09-26', 3000000.00, 11300.00, 'VIGENTE'),
(369, 'POL-2026-00369', 9, 2, 7, '2026-09-18', '2027-09-17', 400000.00, 11700.00, 'VIGENTE'),
(370, 'POL-2024-00370', 33, 6, 6, '2024-08-10', '2025-08-09', 1000000.00, 8100.00, 'VENCIDA'),
(371, 'POL-2024-00371', 49, 8, 2, '2024-12-02', '2025-12-01', 1000000.00, 4500.00, 'VENCIDA'),
(372, 'POL-2026-00372', 65, 2, 2, '2026-02-03', '2027-02-02', 200000.00, 8100.00, 'VIGENTE'),
(373, 'POL-2026-00373', 20, 7, 2, '2026-07-29', '2027-07-28', 5000000.00, 16500.00, 'VIGENTE'),
(374, 'POL-2025-00374', 1, 7, 1, '2025-05-26', '2026-05-25', 5000000.00, 16500.00, 'VENCIDA'),
(375, 'POL-2025-00375', 95, 4, 2, '2025-07-04', '2026-04-05', 3000000.00, 24223.75, 'CANCELADA'),
(376, 'POL-2023-00376', 28, 8, 2, '2023-03-30', '2024-03-29', 500000.00, 3000.00, 'VENCIDA'),
(377, 'POL-2026-00377', 75, 3, 3, '2026-09-24', '2027-09-23', 250000.00, 12500.00, 'VIGENTE'),
(378, 'POL-2026-00378', 60, 1, 4, '2026-07-23', '2027-07-22', 200000.00, 3300.00, 'VIGENTE'),
(379, 'POL-2026-00379', 87, 2, 1, '2026-08-24', '2027-08-23', 200000.00, 8100.00, 'VIGENTE'),
(380, 'POL-2023-00380', 20, 7, 1, '2023-05-08', '2024-05-07', 5000000.00, 16500.00, 'VENCIDA'),
(381, 'POL-2026-00381', 107, 4, 4, '2026-01-17', '2027-01-16', 1000000.00, 1724.50, 'VIGENTE'),
(382, 'POL-2024-00382', 100, 6, 6, '2024-04-10', '2025-04-09', 3000000.00, 11300.00, 'VENCIDA'),
(383, 'POL-2025-00383', 77, 7, 4, '2025-10-21', '2026-10-20', 3000000.00, 13500.00, 'VENCIDA'),
(384, 'POL-2024-00384', 41, 7, 5, '2024-08-11', '2025-08-10', 3000000.00, 13500.00, 'VENCIDA'),
(385, 'POL-2026-00385', 120, 6, 5, '2026-04-29', '2027-04-28', 3000000.00, 11300.00, 'VIGENTE'),
(386, 'POL-2025-00386', 90, 1, 2, '2025-12-05', '2026-07-21', 200000.00, 3300.00, 'CANCELADA'),
(387, 'POL-2026-00387', 25, 6, 6, '2026-06-05', '2026-10-17', 1000000.00, 8100.00, 'CANCELADA'),
(388, 'POL-2025-00388', 10, 8, 4, '2025-02-21', '2025-11-01', 1000000.00, 4500.00, 'CANCELADA'),
(389, 'POL-2024-00389', 111, 6, 8, '2024-07-06', '2025-07-05', 1000000.00, 8100.00, 'VENCIDA'),
(390, 'POL-2024-00390', 10, 2, 7, '2024-10-31', '2025-10-30', 150000.00, 7200.00, 'VENCIDA'),
(391, 'POL-2023-00391', 25, 9, 1, '2023-03-22', '2023-04-23', 500000.00, 4200.00, 'CANCELADA'),
(392, 'POL-2026-00392', 65, 2, 2, '2026-06-23', '2027-06-22', 250000.00, 9000.00, 'VIGENTE'),
(393, 'POL-2024-00393', 13, 3, 8, '2024-02-22', '2025-02-21', 400000.00, 15800.00, 'VENCIDA'),
(394, 'POL-2023-00394', 111, 4, 2, '2023-11-08', '2024-11-07', 1500000.00, 1825.54, 'VENCIDA'),
(395, 'POL-2026-00395', 75, 6, 7, '2026-01-13', '2027-01-12', 3000000.00, 11300.00, 'VIGENTE'),
(396, 'POL-2025-00396', 75, 9, 6, '2025-08-03', '2026-08-02', 5000000.00, 22200.00, 'VENCIDA'),
(397, 'POL-2024-00397', 25, 5, 1, '2024-11-04', '2025-11-03', 1000000.00, 3151.96, 'VENCIDA'),
(398, 'POL-2025-00398', 115, 2, 7, '2025-09-08', '2026-09-07', 200000.00, 8100.00, 'VENCIDA'),
(399, 'POL-2026-00399', 35, 4, 2, '2026-08-21', '2027-08-20', 1000000.00, 2917.43, 'VIGENTE'),
(400, 'POL-2026-00400', 60, 4, 4, '2026-09-16', '2027-09-15', 1500000.00, 2022.55, 'VIGENTE');

-- Pagos de prima (1139 registros)
INSERT INTO pagos_prima (pago_id, poliza_id, fecha_pago, monto, metodo) VALUES
(1, 1, '2024-02-07', 3500.00, 'TRANSFERENCIA'),
(2, 2, '2025-12-12', 13600.00, 'TARJETA'),
(3, 3, '2026-01-01', 11700.00, 'EFECTIVO'),
(4, 4, '2025-10-13', 3375.00, 'DOMICILIACION'),
(5, 4, '2026-01-16', 3375.00, 'TARJETA'),
(6, 4, '2026-04-18', 3375.00, 'TARJETA'),
(7, 4, '2026-07-15', 3375.00, 'TRANSFERENCIA'),
(8, 5, '2026-08-19', 2825.00, 'TARJETA'),
(9, 5, '2026-11-18', 2825.00, 'DOMICILIACION'),
(10, 6, '2025-07-01', 308.33, 'TRANSFERENCIA'),
(11, 6, '2025-07-31', 308.33, 'TARJETA'),
(12, 6, '2025-09-01', 308.33, 'EFECTIVO'),
(13, 6, '2025-09-27', 308.33, 'DOMICILIACION'),
(14, 6, '2025-11-02', 308.33, 'DOMICILIACION'),
(15, 6, '2025-11-29', 308.33, 'DOMICILIACION'),
(16, 6, '2025-12-30', 308.33, 'TRANSFERENCIA'),
(17, 6, '2026-01-28', 308.33, 'TARJETA'),
(18, 6, '2026-03-05', 308.33, 'DOMICILIACION'),
(19, 6, '2026-03-29', 308.33, 'DOMICILIACION'),
(20, 6, '2026-05-03', 308.33, 'TARJETA'),
(21, 6, '2026-05-30', 308.37, 'TRANSFERENCIA'),
(22, 7, '2024-07-27', 15300.00, 'EFECTIVO'),
(23, 9, '2026-10-23', 5850.00, 'TRANSFERENCIA'),
(24, 10, '2025-12-04', 4996.95, 'TARJETA'),
(25, 10, '2026-05-31', 4996.95, 'TRANSFERENCIA'),
(26, 11, '2025-10-13', 3825.00, 'DOMICILIACION'),
(27, 11, '2026-01-13', 3825.00, 'TRANSFERENCIA'),
(28, 11, '2026-04-08', 3825.00, 'DOMICILIACION'),
(29, 11, '2026-07-12', 3825.00, 'TARJETA'),
(30, 12, '2025-07-22', 11700.00, 'TARJETA'),
(31, 13, '2025-06-27', 775.00, 'TRANSFERENCIA'),
(32, 13, '2025-09-26', 775.00, 'TARJETA'),
(33, 13, '2026-01-01', 775.00, 'TRANSFERENCIA'),
(34, 13, '2026-04-01', 775.00, 'TRANSFERENCIA'),
(35, 14, '2026-04-12', 3700.00, 'TARJETA'),
(36, 15, '2024-10-07', 10200.00, 'TARJETA'),
(37, 16, '2025-04-12', 5343.31, 'TRANSFERENCIA'),
(38, 16, '2025-07-09', 5343.31, 'TARJETA'),
(39, 16, '2025-10-08', 5343.31, 'DOMICILIACION'),
(40, 16, '2026-01-09', 5343.29, 'DOMICILIACION'),
(41, 17, '2025-09-09', 3550.00, 'DOMICILIACION'),
(42, 17, '2025-12-07', 3550.00, 'DOMICILIACION'),
(43, 17, '2026-03-11', 3550.00, 'TARJETA'),
(44, 17, '2026-06-11', 3550.00, 'DOMICILIACION'),
(45, 18, '2026-08-29', 3500.00, 'TRANSFERENCIA'),
(46, 19, '2025-06-29', 15300.00, 'TARJETA'),
(47, 20, '2026-08-26', 3000.00, 'EFECTIVO'),
(48, 21, '2025-03-25', 8100.00, 'EFECTIVO'),
(49, 22, '2026-11-02', 12500.00, 'TRANSFERENCIA'),
(50, 23, '2024-08-12', 10383.59, 'TRANSFERENCIA'),
(51, 24, '2025-01-15', 7900.00, 'TARJETA'),
(52, 25, '2024-02-26', 1650.00, 'TRANSFERENCIA'),
(53, 25, '2024-08-26', 1650.00, 'TARJETA'),
(54, 26, '2024-12-07', 8100.00, 'TARJETA'),
(55, 27, '2023-08-25', 2825.00, 'DOMICILIACION'),
(56, 27, '2023-11-25', 2825.00, 'TARJETA'),
(57, 27, '2024-02-25', 2825.00, 'TARJETA'),
(58, 27, '2024-05-28', 2825.00, 'EFECTIVO'),
(59, 28, '2025-11-19', 1683.33, 'DOMICILIACION'),
(60, 28, '2025-12-15', 1683.33, 'DOMICILIACION'),
(61, 28, '2026-01-16', 1683.33, 'TARJETA'),
(62, 28, '2026-02-16', 1683.33, 'TRANSFERENCIA'),
(63, 28, '2026-03-15', 1683.33, 'TRANSFERENCIA'),
(64, 28, '2026-04-16', 1683.33, 'TRANSFERENCIA'),
(65, 28, '2026-05-15', 1683.33, 'TRANSFERENCIA'),
(66, 28, '2026-06-18', 1683.33, 'DOMICILIACION'),
(67, 28, '2026-07-15', 1683.33, 'DOMICILIACION'),
(68, 28, '2026-08-19', 1683.33, 'DOMICILIACION'),
(69, 28, '2026-09-20', 1683.33, 'TARJETA'),
(70, 28, '2026-10-17', 1683.37, 'TARJETA'),
(71, 29, '2026-03-08', 5100.00, 'TARJETA'),
(72, 30, '2024-11-14', 925.00, 'TARJETA'),
(73, 30, '2025-02-13', 925.00, 'TRANSFERENCIA'),
(74, 30, '2025-05-12', 925.00, 'TARJETA'),
(75, 30, '2025-08-14', 925.00, 'TARJETA'),
(76, 31, '2023-12-13', 8100.00, 'TARJETA'),
(77, 32, '2026-09-03', 3825.00, 'TRANSFERENCIA'),
(78, 33, '2025-10-23', 5050.00, 'TARJETA'),
(79, 33, '2026-01-23', 5050.00, 'DOMICILIACION'),
(80, 33, '2026-04-22', 5050.00, 'EFECTIVO'),
(81, 33, '2026-07-20', 5050.00, 'TRANSFERENCIA'),
(82, 34, '2023-09-30', 350.00, 'TARJETA'),
(83, 34, '2023-10-30', 350.00, 'DOMICILIACION'),
(84, 34, '2023-11-28', 350.00, 'TRANSFERENCIA'),
(85, 34, '2024-01-01', 350.00, 'TARJETA'),
(86, 34, '2024-02-01', 350.00, 'TRANSFERENCIA'),
(87, 34, '2024-02-27', 350.00, 'TARJETA'),
(88, 34, '2024-03-28', 350.00, 'TRANSFERENCIA'),
(89, 34, '2024-05-02', 350.00, 'DOMICILIACION'),
(90, 34, '2024-05-30', 350.00, 'TRANSFERENCIA'),
(91, 34, '2024-07-01', 350.00, 'TRANSFERENCIA'),
(92, 34, '2024-07-29', 350.00, 'TARJETA'),
(93, 34, '2024-08-29', 350.00, 'TRANSFERENCIA'),
(94, 35, '2026-10-03', 1750.00, 'TRANSFERENCIA'),
(95, 36, '2025-03-24', 10200.00, 'EFECTIVO'),
(96, 37, '2026-02-27', 2529.69, 'TARJETA'),
(97, 37, '2026-08-30', 2529.68, 'TARJETA'),
(98, 38, '2026-08-18', 4050.00, 'TRANSFERENCIA'),
(99, 39, '2026-10-26', 11300.00, 'TARJETA'),
(100, 40, '2023-07-20', 10500.00, 'TRANSFERENCIA'),
(101, 41, '2026-08-29', 11300.00, 'TARJETA'),
(102, 42, '2025-11-20', 8402.99, 'EFECTIVO'),
(103, 43, '2026-03-01', 16421.26, 'TRANSFERENCIA'),
(104, 44, '2024-09-28', 1316.67, 'TRANSFERENCIA'),
(105, 44, '2024-10-31', 1316.67, 'EFECTIVO'),
(106, 44, '2024-11-30', 1316.67, 'TRANSFERENCIA'),
(107, 44, '2025-01-01', 1316.67, 'TRANSFERENCIA'),
(108, 44, '2025-02-03', 1316.67, 'TARJETA'),
(109, 44, '2025-03-01', 1316.67, 'TARJETA'),
(110, 44, '2025-03-31', 1316.67, 'TRANSFERENCIA'),
(111, 44, '2025-04-29', 1316.67, 'TRANSFERENCIA'),
(112, 44, '2025-05-29', 1316.67, 'EFECTIVO'),
(113, 44, '2025-06-28', 1316.67, 'TARJETA'),
(114, 44, '2025-08-03', 1316.67, 'DOMICILIACION'),
(115, 44, '2025-09-03', 1316.63, 'TARJETA'),
(116, 45, '2026-03-14', 7650.00, 'TRANSFERENCIA'),
(117, 45, '2026-09-14', 7650.00, 'TARJETA'),
(118, 46, '2026-03-12', 2625.00, 'TARJETA'),
(119, 46, '2026-06-15', 2625.00, 'TRANSFERENCIA'),
(120, 46, '2026-09-15', 2625.00, 'DOMICILIACION'),
(121, 47, '2024-04-18', 3500.00, 'EFECTIVO'),
(122, 48, '2024-03-07', 2250.00, 'EFECTIVO'),
(123, 48, '2024-09-02', 2250.00, 'TRANSFERENCIA'),
(124, 49, '2026-04-24', 7500.00, 'TARJETA'),
(125, 50, '2025-06-16', 9900.00, 'TRANSFERENCIA'),
(126, 52, '2024-11-12', 775.00, 'TRANSFERENCIA'),
(127, 52, '2025-02-10', 775.00, 'TRANSFERENCIA'),
(128, 52, '2025-05-12', 775.00, 'DOMICILIACION'),
(129, 52, '2025-08-13', 775.00, 'DOMICILIACION'),
(130, 53, '2024-05-23', 9000.00, 'TARJETA'),
(131, 54, '2025-03-26', 308.33, 'EFECTIVO'),
(132, 54, '2025-05-01', 308.33, 'DOMICILIACION'),
(133, 54, '2025-05-26', 308.33, 'TARJETA'),
(134, 55, '2026-10-11', 13600.00, 'TRANSFERENCIA'),
(135, 56, '2023-12-27', 12500.00, 'TARJETA'),
(136, 57, '2026-01-17', 1125.00, 'TRANSFERENCIA'),
(137, 57, '2026-02-15', 1125.00, 'TARJETA'),
(138, 57, '2026-03-11', 1125.00, 'DOMICILIACION'),
(139, 57, '2026-04-17', 1125.00, 'DOMICILIACION'),
(140, 57, '2026-05-12', 1125.00, 'TARJETA'),
(141, 57, '2026-06-11', 1125.00, 'TARJETA'),
(142, 57, '2026-07-15', 1125.00, 'TARJETA'),
(143, 57, '2026-08-12', 1125.00, 'DOMICILIACION'),
(144, 57, '2026-09-12', 1125.00, 'TARJETA'),
(145, 57, '2026-10-14', 1125.00, 'DOMICILIACION'),
(146, 57, '2026-11-12', 1125.00, 'TARJETA'),
(147, 58, '2025-07-16', 2550.00, 'TARJETA'),
(148, 58, '2025-10-17', 2550.00, 'TARJETA'),
(149, 58, '2026-01-11', 2550.00, 'TARJETA'),
(150, 58, '2026-04-11', 2550.00, 'TRANSFERENCIA'),
(151, 59, '2023-04-10', 750.00, 'DOMICILIACION'),
(152, 59, '2023-05-13', 750.00, 'TARJETA'),
(153, 59, '2023-06-08', 750.00, 'DOMICILIACION'),
(154, 59, '2023-07-12', 750.00, 'DOMICILIACION'),
(155, 59, '2023-08-10', 750.00, 'TARJETA'),
(156, 59, '2023-09-09', 750.00, 'DOMICILIACION'),
(157, 59, '2023-10-09', 750.00, 'EFECTIVO'),
(158, 59, '2023-11-10', 750.00, 'DOMICILIACION'),
(159, 59, '2023-12-09', 750.00, 'EFECTIVO'),
(160, 59, '2024-01-08', 750.00, 'TRANSFERENCIA'),
(161, 59, '2024-02-09', 750.00, 'DOMICILIACION'),
(162, 59, '2024-03-09', 750.00, 'TARJETA'),
(163, 60, '2023-05-25', 3100.00, 'TARJETA'),
(164, 61, '2026-04-29', 3500.00, 'TARJETA'),
(165, 62, '2025-03-07', 925.00, 'TARJETA'),
(166, 62, '2025-06-05', 925.00, 'DOMICILIACION'),
(167, 63, '2023-11-05', 9900.00, 'TRANSFERENCIA'),
(168, 64, '2025-10-12', 10300.00, 'TRANSFERENCIA'),
(169, 65, '2024-04-20', 1375.00, 'TRANSFERENCIA'),
(170, 65, '2024-05-23', 1375.00, 'TARJETA'),
(171, 65, '2024-06-22', 1375.00, 'TRANSFERENCIA'),
(172, 65, '2024-07-21', 1375.00, 'DOMICILIACION'),
(173, 65, '2024-08-17', 1375.00, 'TARJETA'),
(174, 65, '2024-09-22', 1375.00, 'TARJETA'),
(175, 65, '2024-10-18', 1375.00, 'TRANSFERENCIA'),
(176, 65, '2024-12-22', 1375.00, 'TRANSFERENCIA'),
(177, 65, '2025-01-22', 1375.00, 'EFECTIVO'),
(178, 65, '2025-02-17', 1375.00, 'EFECTIVO'),
(179, 66, '2025-03-19', 6700.00, 'DOMICILIACION'),
(180, 66, '2025-06-20', 6700.00, 'EFECTIVO'),
(181, 66, '2025-09-18', 6700.00, 'DOMICILIACION'),
(182, 66, '2025-12-19', 6700.00, 'EFECTIVO'),
(183, 67, '2024-06-26', 275.00, 'TRANSFERENCIA'),
(184, 67, '2024-07-28', 275.00, 'TRANSFERENCIA'),
(185, 67, '2024-08-30', 275.00, 'TARJETA'),
(186, 67, '2024-10-01', 275.00, 'TARJETA'),
(187, 67, '2024-10-26', 275.00, 'TARJETA'),
(188, 67, '2024-11-26', 275.00, 'EFECTIVO'),
(189, 67, '2024-12-28', 275.00, 'TARJETA'),
(190, 67, '2025-01-28', 275.00, 'DOMICILIACION'),
(191, 67, '2025-02-27', 275.00, 'TARJETA'),
(192, 69, '2026-05-31', 15800.00, 'TRANSFERENCIA'),
(193, 70, '2024-11-09', 2025.00, 'DOMICILIACION'),
(194, 70, '2025-02-06', 2025.00, 'EFECTIVO'),
(195, 70, '2025-05-07', 2025.00, 'TARJETA'),
(196, 70, '2025-08-06', 2025.00, 'DOMICILIACION'),
(197, 71, '2023-01-14', 4500.00, 'TARJETA'),
(198, 71, '2023-07-15', 4500.00, 'TRANSFERENCIA'),
(199, 72, '2024-10-01', 5650.00, 'EFECTIVO'),
(200, 72, '2025-04-02', 5650.00, 'TARJETA'),
(201, 73, '2025-08-23', 24850.03, 'TRANSFERENCIA'),
(202, 74, '2025-10-06', 2850.00, 'TARJETA'),
(203, 74, '2026-01-03', 2850.00, 'TRANSFERENCIA'),
(204, 74, '2026-04-06', 2850.00, 'TARJETA'),
(205, 74, '2026-07-05', 2850.00, 'EFECTIVO'),
(206, 75, '2024-05-30', 9000.00, 'TARJETA'),
(207, 76, '2026-06-11', 6200.00, 'TARJETA'),
(208, 77, '2024-01-29', 8100.00, 'EFECTIVO'),
(209, 78, '2026-02-21', 5050.00, 'EFECTIVO'),
(210, 78, '2026-05-25', 5050.00, 'EFECTIVO'),
(211, 78, '2026-08-24', 5050.00, 'DOMICILIACION'),
(212, 78, '2026-11-22', 5050.00, 'DOMICILIACION'),
(213, 79, '2024-09-20', 1183.33, 'DOMICILIACION'),
(214, 79, '2024-10-20', 1183.33, 'EFECTIVO'),
(215, 79, '2024-11-17', 1183.33, 'DOMICILIACION'),
(216, 79, '2024-12-19', 1183.33, 'EFECTIVO'),
(217, 79, '2025-01-17', 1183.33, 'TRANSFERENCIA'),
(218, 79, '2025-02-21', 1183.33, 'TARJETA'),
(219, 79, '2025-03-20', 1183.33, 'DOMICILIACION'),
(220, 79, '2025-04-19', 1183.33, 'DOMICILIACION'),
(221, 79, '2025-05-17', 1183.33, 'DOMICILIACION'),
(222, 79, '2025-06-18', 1183.33, 'TARJETA'),
(223, 79, '2025-07-22', 1183.33, 'TARJETA'),
(224, 79, '2025-08-21', 1183.37, 'DOMICILIACION'),
(225, 80, '2026-01-21', 7200.00, 'TRANSFERENCIA'),
(226, 81, '2024-07-26', 2025.00, 'TARJETA'),
(227, 81, '2025-01-28', 2025.00, 'DOMICILIACION'),
(228, 81, '2025-04-28', 2025.00, 'TARJETA'),
(229, 82, '2026-03-05', 675.00, 'TRANSFERENCIA'),
(230, 82, '2026-04-11', 675.00, 'TARJETA'),
(231, 82, '2026-05-10', 675.00, 'TRANSFERENCIA'),
(232, 82, '2026-06-08', 675.00, 'TARJETA'),
(233, 83, '2025-06-05', 2250.00, 'TARJETA'),
(234, 83, '2025-09-05', 2250.00, 'TRANSFERENCIA'),
(235, 83, '2025-12-05', 2250.00, 'TARJETA'),
(236, 83, '2026-03-05', 2250.00, 'DOMICILIACION'),
(237, 84, '2023-11-17', 2925.00, 'TRANSFERENCIA'),
(238, 84, '2024-02-19', 2925.00, 'TARJETA'),
(239, 84, '2024-05-15', 2925.00, 'TARJETA'),
(240, 84, '2024-08-21', 2925.00, 'DOMICILIACION'),
(241, 85, '2026-07-19', 9168.77, 'TRANSFERENCIA'),
(242, 85, '2026-10-19', 9168.77, 'TRANSFERENCIA'),
(243, 86, '2026-10-16', 308.33, 'EFECTIVO'),
(244, 86, '2026-11-18', 308.33, 'DOMICILIACION'),
(245, 87, '2024-08-28', 291.67, 'TRANSFERENCIA'),
(246, 87, '2024-09-26', 291.67, 'EFECTIVO'),
(247, 87, '2024-10-25', 291.67, 'TRANSFERENCIA'),
(248, 87, '2024-11-23', 291.67, 'TRANSFERENCIA'),
(249, 87, '2024-12-23', 291.67, 'TRANSFERENCIA'),
(250, 87, '2025-01-24', 291.67, 'TARJETA'),
(251, 87, '2025-02-23', 291.67, 'DOMICILIACION'),
(252, 87, '2025-03-24', 291.67, 'EFECTIVO'),
(253, 87, '2025-04-26', 291.67, 'TARJETA'),
(254, 87, '2025-05-27', 291.67, 'DOMICILIACION'),
(255, 87, '2025-06-28', 291.67, 'TARJETA'),
(256, 87, '2025-07-26', 291.63, 'TARJETA'),
(257, 88, '2026-05-03', 2575.00, 'TARJETA'),
(258, 88, '2026-07-29', 2575.00, 'TRANSFERENCIA'),
(259, 88, '2026-10-31', 2575.00, 'EFECTIVO'),
(260, 89, '2026-04-10', 1650.00, 'TARJETA'),
(261, 89, '2026-10-09', 1650.00, 'TARJETA'),
(262, 90, '2026-09-13', 5650.00, 'TRANSFERENCIA'),
(263, 91, '2025-04-07', 1870.67, 'TRANSFERENCIA'),
(264, 91, '2025-05-03', 1870.67, 'EFECTIVO'),
(265, 91, '2025-06-04', 1870.67, 'DOMICILIACION'),
(266, 92, '2026-01-21', 8250.00, 'TRANSFERENCIA'),
(267, 92, '2026-07-25', 8250.00, 'TARJETA'),
(268, 94, '2025-01-22', 7650.00, 'TARJETA'),
(269, 94, '2025-07-18', 7650.00, 'TARJETA'),
(270, 95, '2025-09-20', 1932.32, 'EFECTIVO'),
(271, 95, '2026-03-17', 1932.31, 'TRANSFERENCIA'),
(272, 96, '2026-06-20', 8250.00, 'TARJETA'),
(273, 97, '2024-10-22', 2550.00, 'TARJETA'),
(274, 97, '2025-01-28', 2550.00, 'TARJETA'),
(275, 97, '2025-04-23', 2550.00, 'DOMICILIACION'),
(276, 97, '2025-07-27', 2550.00, 'TARJETA'),
(277, 98, '2025-02-08', 7200.00, 'TARJETA'),
(278, 99, '2025-06-05', 20200.00, 'TRANSFERENCIA'),
(279, 100, '2026-08-13', 2025.00, 'DOMICILIACION'),
(280, 100, '2026-11-13', 2025.00, 'TRANSFERENCIA'),
(281, 101, '2024-09-30', 11400.00, 'TRANSFERENCIA'),
(282, 102, '2026-08-29', 5650.00, 'TRANSFERENCIA'),
(283, 103, '2026-07-07', 3100.00, 'TRANSFERENCIA'),
(284, 105, '2023-04-14', 5650.00, 'TARJETA'),
(285, 105, '2023-10-17', 5650.00, 'TARJETA'),
(286, 106, '2026-01-29', 10200.00, 'TARJETA'),
(287, 107, '2023-08-08', 1850.00, 'TRANSFERENCIA'),
(288, 107, '2024-02-08', 1850.00, 'TRANSFERENCIA'),
(289, 108, '2024-08-05', 750.00, 'DOMICILIACION'),
(290, 108, '2024-11-09', 750.00, 'TRANSFERENCIA'),
(291, 108, '2025-02-07', 750.00, 'TARJETA'),
(292, 108, '2025-05-04', 750.00, 'DOMICILIACION'),
(293, 109, '2025-11-15', 7500.00, 'TRANSFERENCIA'),
(294, 110, '2026-10-17', 950.00, 'TRANSFERENCIA'),
(295, 110, '2026-11-22', 950.00, 'TARJETA'),
(296, 111, '2024-12-19', 625.00, 'DOMICILIACION'),
(297, 111, '2025-01-19', 625.00, 'DOMICILIACION'),
(298, 111, '2025-02-18', 625.00, 'DOMICILIACION'),
(299, 111, '2025-03-17', 625.00, 'DOMICILIACION'),
(300, 111, '2025-04-20', 625.00, 'TARJETA'),
(301, 111, '2025-05-20', 625.00, 'DOMICILIACION'),
(302, 111, '2025-06-14', 625.00, 'TRANSFERENCIA'),
(303, 111, '2025-07-14', 625.00, 'TRANSFERENCIA'),
(304, 111, '2025-08-19', 625.00, 'DOMICILIACION'),
(305, 111, '2025-09-16', 625.00, 'TRANSFERENCIA'),
(306, 111, '2025-10-16', 625.00, 'TRANSFERENCIA'),
(307, 111, '2025-11-16', 625.00, 'DOMICILIACION'),
(308, 112, '2024-07-25', 2425.16, 'TRANSFERENCIA'),
(309, 113, '2024-04-22', 24000.00, 'EFECTIVO'),
(310, 114, '2023-03-04', 275.00, 'TARJETA'),
(311, 114, '2023-04-01', 275.00, 'TRANSFERENCIA'),
(312, 114, '2023-05-01', 275.00, 'TARJETA'),
(313, 114, '2023-05-29', 275.00, 'TARJETA'),
(314, 114, '2023-06-27', 275.00, 'DOMICILIACION'),
(315, 114, '2023-08-27', 275.00, 'DOMICILIACION'),
(316, 115, '2025-12-29', 11300.00, 'TRANSFERENCIA'),
(317, 116, '2025-03-25', 6750.00, 'EFECTIVO'),
(318, 116, '2025-09-26', 6750.00, 'TRANSFERENCIA'),
(319, 117, '2024-09-10', 5050.00, 'DOMICILIACION'),
(320, 117, '2024-12-09', 5050.00, 'TARJETA'),
(321, 117, '2025-03-09', 5050.00, 'DOMICILIACION'),
(322, 117, '2025-06-14', 5050.00, 'DOMICILIACION'),
(323, 118, '2025-09-21', 17036.05, 'TARJETA'),
(324, 119, '2026-07-07', 3950.00, 'TRANSFERENCIA'),
(325, 119, '2026-10-03', 3950.00, 'TRANSFERENCIA'),
(326, 120, '2026-09-28', 1724.50, 'TRANSFERENCIA'),
(327, 121, '2023-12-24', 16500.00, 'TRANSFERENCIA'),
(328, 122, '2026-08-12', 1154.18, 'TARJETA'),
(329, 123, '2025-11-17', 11300.00, 'TARJETA'),
(330, 124, '2024-02-27', 3700.00, 'TRANSFERENCIA'),
(331, 125, '2026-03-11', 10200.00, 'TARJETA'),
(332, 126, '2026-02-22', 15300.00, 'EFECTIVO'),
(333, 127, '2026-05-10', 3750.00, 'EFECTIVO'),
(334, 127, '2026-11-13', 3750.00, 'TARJETA'),
(335, 128, '2023-03-19', 2625.00, 'TRANSFERENCIA'),
(336, 128, '2023-06-18', 2625.00, 'TARJETA'),
(337, 128, '2023-09-17', 2625.00, 'DOMICILIACION'),
(338, 128, '2023-12-21', 2625.00, 'TRANSFERENCIA'),
(339, 129, '2023-10-21', 5322.99, 'EFECTIVO'),
(340, 130, '2026-01-23', 2250.00, 'TARJETA'),
(341, 130, '2026-04-22', 2250.00, 'DOMICILIACION'),
(342, 130, '2026-10-23', 2250.00, 'TARJETA'),
(343, 131, '2026-03-10', 775.00, 'DOMICILIACION'),
(344, 131, '2026-06-11', 775.00, 'TRANSFERENCIA'),
(345, 131, '2026-09-09', 775.00, 'TRANSFERENCIA'),
(346, 132, '2024-03-25', 3100.00, 'TARJETA'),
(347, 133, '2026-03-24', 775.00, 'TARJETA'),
(348, 133, '2026-06-21', 775.00, 'TRANSFERENCIA'),
(349, 133, '2026-09-21', 775.00, 'TRANSFERENCIA'),
(350, 134, '2023-06-30', 750.00, 'DOMICILIACION'),
(351, 134, '2023-08-01', 750.00, 'TARJETA'),
(352, 134, '2023-08-29', 750.00, 'TARJETA'),
(353, 134, '2023-10-02', 750.00, 'TARJETA'),
(354, 134, '2023-11-01', 750.00, 'TRANSFERENCIA'),
(355, 134, '2023-11-27', 750.00, 'EFECTIVO'),
(356, 134, '2023-12-28', 750.00, 'TARJETA'),
(357, 134, '2024-01-27', 750.00, 'TRANSFERENCIA'),
(358, 134, '2024-03-03', 750.00, 'EFECTIVO'),
(359, 134, '2024-03-27', 750.00, 'DOMICILIACION'),
(360, 134, '2024-05-02', 750.00, 'EFECTIVO'),
(361, 134, '2024-05-26', 750.00, 'EFECTIVO'),
(362, 135, '2025-12-21', 750.00, 'TARJETA'),
(363, 135, '2026-01-24', 750.00, 'TARJETA'),
(364, 135, '2026-02-22', 750.00, 'DOMICILIACION'),
(365, 135, '2026-03-24', 750.00, 'DOMICILIACION'),
(366, 135, '2026-04-25', 750.00, 'TARJETA'),
(367, 135, '2026-05-21', 750.00, 'TRANSFERENCIA'),
(368, 135, '2026-06-24', 750.00, 'DOMICILIACION'),
(369, 135, '2026-07-23', 750.00, 'TARJETA'),
(370, 135, '2026-08-23', 750.00, 'DOMICILIACION'),
(371, 135, '2026-09-19', 750.00, 'TRANSFERENCIA'),
(372, 135, '2026-10-23', 750.00, 'DOMICILIACION'),
(373, 135, '2026-11-22', 750.00, 'TRANSFERENCIA'),
(374, 136, '2026-03-18', 1125.00, 'TARJETA'),
(375, 136, '2026-04-16', 1125.00, 'DOMICILIACION'),
(376, 136, '2026-05-14', 1125.00, 'DOMICILIACION'),
(377, 136, '2026-06-17', 1125.00, 'TARJETA'),
(378, 136, '2026-07-18', 1125.00, 'TRANSFERENCIA'),
(379, 136, '2026-08-17', 1125.00, 'TRANSFERENCIA'),
(380, 136, '2026-09-12', 1125.00, 'TRANSFERENCIA'),
(381, 136, '2026-10-15', 1125.00, 'TARJETA'),
(382, 136, '2026-11-17', 1125.00, 'EFECTIVO'),
(383, 137, '2024-11-22', 2550.00, 'TRANSFERENCIA'),
(384, 137, '2025-02-20', 2550.00, 'TRANSFERENCIA'),
(385, 137, '2025-05-24', 2550.00, 'TRANSFERENCIA'),
(386, 137, '2025-08-20', 2550.00, 'DOMICILIACION'),
(387, 138, '2026-04-04', 3750.00, 'TARJETA'),
(388, 138, '2026-10-02', 3750.00, 'TRANSFERENCIA'),
(389, 139, '2024-12-22', 11300.00, 'TARJETA'),
(390, 140, '2024-10-01', 1500.00, 'TRANSFERENCIA'),
(391, 140, '2025-03-31', 1500.00, 'TRANSFERENCIA'),
(392, 141, '2025-10-24', 807.03, 'TRANSFERENCIA'),
(393, 141, '2026-04-20', 807.02, 'TARJETA'),
(394, 142, '2026-09-06', 275.00, 'TRANSFERENCIA'),
(395, 142, '2026-10-08', 275.00, 'TRANSFERENCIA'),
(396, 142, '2026-11-06', 275.00, 'EFECTIVO'),
(397, 143, '2026-10-11', 720.03, 'TRANSFERENCIA'),
(398, 144, '2024-04-29', 2264.90, 'TARJETA'),
(399, 145, '2025-10-09', 4950.00, 'EFECTIVO'),
(400, 145, '2026-04-06', 4950.00, 'EFECTIVO'),
(401, 146, '2026-01-01', 2025.00, 'DOMICILIACION'),
(402, 146, '2026-04-04', 2025.00, 'TARJETA'),
(403, 146, '2026-10-05', 2025.00, 'DOMICILIACION'),
(404, 147, '2025-07-16', 2812.86, 'TARJETA'),
(405, 147, '2026-01-18', 2812.86, 'TARJETA'),
(406, 148, '2026-06-11', 6800.00, 'TRANSFERENCIA'),
(407, 149, '2026-02-10', 3700.00, 'TRANSFERENCIA'),
(408, 150, '2025-01-11', 516.67, 'DOMICILIACION'),
(409, 150, '2025-02-09', 516.67, 'DOMICILIACION'),
(410, 150, '2025-03-12', 516.67, 'TRANSFERENCIA'),
(411, 150, '2025-04-10', 516.67, 'TARJETA'),
(412, 150, '2025-05-12', 516.67, 'TRANSFERENCIA'),
(413, 150, '2025-06-11', 516.67, 'TRANSFERENCIA'),
(414, 150, '2025-07-14', 516.67, 'TRANSFERENCIA'),
(415, 150, '2025-08-13', 516.67, 'TRANSFERENCIA'),
(416, 150, '2025-09-10', 516.67, 'TRANSFERENCIA'),
(417, 150, '2025-10-12', 516.67, 'TARJETA'),
(418, 150, '2025-11-15', 516.67, 'EFECTIVO'),
(419, 150, '2025-12-12', 516.63, 'EFECTIVO'),
(420, 151, '2025-03-16', 1140.31, 'TARJETA'),
(421, 151, '2025-09-12', 1140.31, 'TRANSFERENCIA'),
(422, 152, '2023-10-07', 9508.99, 'TARJETA'),
(423, 153, '2025-06-28', 875.00, 'DOMICILIACION'),
(424, 153, '2025-10-03', 875.00, 'TARJETA'),
(425, 153, '2025-12-28', 875.00, 'TRANSFERENCIA'),
(426, 154, '2026-02-02', 13500.00, 'EFECTIVO'),
(427, 155, '2023-12-19', 3500.00, 'TRANSFERENCIA'),
(428, 156, '2024-12-27', 2250.00, 'TRANSFERENCIA'),
(429, 157, '2026-02-08', 3100.00, 'TRANSFERENCIA'),
(430, 158, '2025-01-19', 7200.00, 'EFECTIVO'),
(431, 159, '2026-09-30', 675.00, 'DOMICILIACION'),
(432, 159, '2026-10-27', 675.00, 'TARJETA'),
(433, 160, '2024-05-20', 3500.00, 'TARJETA'),
(434, 161, '2024-08-30', 2475.00, 'DOMICILIACION'),
(435, 161, '2024-11-28', 2475.00, 'TRANSFERENCIA'),
(436, 161, '2025-03-05', 2475.00, 'TARJETA'),
(437, 161, '2025-06-03', 2475.00, 'TARJETA'),
(438, 162, '2025-12-15', 10500.00, 'TRANSFERENCIA'),
(439, 163, '2026-10-30', 8100.00, 'TRANSFERENCIA'),
(440, 164, '2026-10-16', 2025.00, 'EFECTIVO'),
(441, 165, '2023-03-01', 1850.00, 'TRANSFERENCIA'),
(442, 165, '2023-08-30', 1850.00, 'TRANSFERENCIA'),
(443, 166, '2025-03-10', 24000.00, 'TARJETA'),
(444, 167, '2024-03-11', 16500.00, 'EFECTIVO'),
(445, 168, '2024-05-17', 6200.00, 'TARJETA'),
(446, 169, '2025-10-21', 825.00, 'TARJETA'),
(447, 169, '2025-11-17', 825.00, 'TARJETA'),
(448, 169, '2025-12-22', 825.00, 'DOMICILIACION'),
(449, 169, '2026-01-21', 825.00, 'TARJETA'),
(450, 169, '2026-02-22', 825.00, 'TARJETA'),
(451, 169, '2026-03-19', 825.00, 'TARJETA'),
(452, 169, '2026-04-23', 825.00, 'DOMICILIACION'),
(453, 169, '2026-05-21', 825.00, 'DOMICILIACION'),
(454, 169, '2026-06-23', 825.00, 'TARJETA'),
(455, 169, '2026-07-19', 825.00, 'TRANSFERENCIA'),
(456, 169, '2026-08-23', 825.00, 'TRANSFERENCIA'),
(457, 169, '2026-09-21', 825.00, 'DOMICILIACION'),
(458, 170, '2023-05-14', 2250.00, 'TARJETA'),
(459, 170, '2023-08-14', 2250.00, 'DOMICILIACION'),
(460, 170, '2023-11-13', 2250.00, 'TRANSFERENCIA'),
(461, 170, '2024-02-13', 2250.00, 'TARJETA'),
(462, 171, '2025-10-24', 2025.00, 'DOMICILIACION'),
(463, 171, '2026-01-23', 2025.00, 'DOMICILIACION'),
(464, 171, '2026-04-27', 2025.00, 'DOMICILIACION'),
(465, 171, '2026-07-24', 2025.00, 'TRANSFERENCIA'),
(466, 172, '2023-01-13', 4500.00, 'TARJETA'),
(467, 172, '2023-07-17', 4500.00, 'TARJETA'),
(468, 173, '2024-01-01', 6200.00, 'TRANSFERENCIA'),
(469, 174, '2023-08-28', 8100.00, 'EFECTIVO'),
(470, 175, '2024-06-11', 20200.00, 'TRANSFERENCIA'),
(471, 176, '2025-09-26', 1650.00, 'EFECTIVO'),
(472, 176, '2026-03-26', 1650.00, 'TARJETA'),
(473, 177, '2023-06-28', 3300.00, 'TRANSFERENCIA'),
(474, 178, '2023-09-15', 11300.00, 'TRANSFERENCIA'),
(475, 179, '2024-01-21', 4050.00, 'TARJETA'),
(476, 179, '2024-07-22', 4050.00, 'TRANSFERENCIA'),
(477, 180, '2026-05-24', 700.89, 'EFECTIVO'),
(478, 180, '2026-06-26', 700.89, 'TARJETA'),
(479, 180, '2026-07-22', 700.89, 'TRANSFERENCIA'),
(480, 180, '2026-08-25', 700.89, 'TARJETA'),
(481, 180, '2026-09-26', 700.89, 'DOMICILIACION'),
(482, 180, '2026-10-24', 700.89, 'TARJETA'),
(483, 181, '2025-09-21', 750.00, 'TARJETA'),
(484, 181, '2025-12-17', 750.00, 'TARJETA'),
(485, 181, '2026-03-21', 750.00, 'TARJETA'),
(486, 181, '2026-06-21', 750.00, 'TARJETA'),
(487, 182, '2023-12-03', 1804.99, 'DOMICILIACION'),
(488, 182, '2024-03-03', 1804.99, 'DOMICILIACION'),
(489, 182, '2024-06-01', 1804.99, 'TARJETA'),
(490, 182, '2024-08-31', 1804.98, 'EFECTIVO'),
(491, 183, '2026-04-27', 13500.00, 'TARJETA'),
(492, 184, '2025-01-07', 12500.00, 'TRANSFERENCIA'),
(493, 185, '2024-12-11', 12500.00, 'TRANSFERENCIA'),
(494, 186, '2026-07-19', 1650.00, 'TRANSFERENCIA'),
(495, 187, '2025-11-17', 2625.00, 'TARJETA'),
(496, 187, '2026-05-15', 2625.00, 'DOMICILIACION'),
(497, 187, '2026-08-15', 2625.00, 'TARJETA'),
(498, 188, '2025-02-02', 2925.00, 'TARJETA'),
(499, 188, '2025-05-02', 2925.00, 'TRANSFERENCIA'),
(500, 188, '2025-08-03', 2925.00, 'DOMICILIACION'),
(501, 188, '2025-10-30', 2925.00, 'EFECTIVO'),
(502, 189, '2025-02-03', 833.66, 'TARJETA'),
(503, 189, '2025-07-28', 833.65, 'TARJETA'),
(504, 190, '2024-03-14', 1650.00, 'TRANSFERENCIA'),
(505, 190, '2024-09-08', 1650.00, 'TRANSFERENCIA'),
(506, 191, '2024-03-03', 4500.00, 'TARJETA'),
(507, 191, '2024-08-30', 4500.00, 'TRANSFERENCIA'),
(508, 192, '2024-07-24', 5008.63, 'TRANSFERENCIA'),
(509, 192, '2025-01-25', 5008.62, 'TARJETA'),
(510, 193, '2026-09-19', 11300.00, 'TARJETA'),
(511, 194, '2026-03-07', 4050.00, 'TRANSFERENCIA'),
(512, 194, '2026-09-05', 4050.00, 'TRANSFERENCIA'),
(513, 195, '2024-11-14', 3000.00, 'TRANSFERENCIA'),
(514, 196, '2024-12-30', 875.00, 'DOMICILIACION'),
(515, 196, '2025-01-29', 875.00, 'DOMICILIACION'),
(516, 196, '2025-03-05', 875.00, 'EFECTIVO'),
(517, 196, '2025-04-03', 875.00, 'TRANSFERENCIA'),
(518, 196, '2025-04-30', 875.00, 'TARJETA'),
(519, 196, '2025-06-03', 875.00, 'TARJETA'),
(520, 196, '2025-06-28', 875.00, 'DOMICILIACION'),
(521, 196, '2025-07-29', 875.00, 'TRANSFERENCIA'),
(522, 196, '2025-08-29', 875.00, 'DOMICILIACION'),
(523, 196, '2025-09-30', 875.00, 'DOMICILIACION'),
(524, 196, '2025-11-02', 875.00, 'DOMICILIACION'),
(525, 196, '2025-11-30', 875.00, 'TRANSFERENCIA'),
(526, 197, '2025-08-20', 7200.00, 'EFECTIVO'),
(527, 198, '2025-12-11', 12500.00, 'EFECTIVO'),
(528, 199, '2024-09-07', 8100.00, 'TARJETA'),
(529, 200, '2025-01-02', 3550.00, 'TRANSFERENCIA'),
(530, 200, '2025-04-05', 3550.00, 'TARJETA'),
(531, 200, '2025-07-03', 3550.00, 'TARJETA'),
(532, 200, '2025-10-02', 3550.00, 'EFECTIVO'),
(533, 201, '2025-12-30', 2250.00, 'TRANSFERENCIA'),
(534, 202, '2024-12-11', 1275.00, 'TARJETA'),
(535, 202, '2025-01-13', 1275.00, 'DOMICILIACION'),
(536, 202, '2025-02-13', 1275.00, 'EFECTIVO'),
(537, 202, '2025-03-11', 1275.00, 'TARJETA'),
(538, 202, '2025-04-12', 1275.00, 'DOMICILIACION'),
(539, 202, '2025-05-12', 1275.00, 'DOMICILIACION'),
(540, 202, '2025-06-14', 1275.00, 'TARJETA'),
(541, 202, '2025-07-15', 1275.00, 'TARJETA'),
(542, 202, '2025-08-11', 1275.00, 'TRANSFERENCIA'),
(543, 202, '2025-09-11', 1275.00, 'TRANSFERENCIA'),
(544, 202, '2025-10-12', 1275.00, 'EFECTIVO'),
(545, 202, '2025-11-11', 1275.00, 'EFECTIVO'),
(546, 203, '2025-01-10', 875.00, 'DOMICILIACION'),
(547, 203, '2025-02-05', 875.00, 'TRANSFERENCIA'),
(548, 203, '2025-03-06', 875.00, 'TARJETA'),
(549, 203, '2025-04-08', 875.00, 'TRANSFERENCIA'),
(550, 203, '2025-05-06', 875.00, 'TARJETA'),
(551, 203, '2025-06-05', 875.00, 'EFECTIVO'),
(552, 203, '2025-07-07', 875.00, 'TRANSFERENCIA'),
(553, 203, '2025-08-09', 875.00, 'TARJETA'),
(554, 203, '2025-09-07', 875.00, 'DOMICILIACION'),
(555, 203, '2025-10-09', 875.00, 'EFECTIVO'),
(556, 203, '2025-11-07', 875.00, 'DOMICILIACION'),
(557, 203, '2025-12-09', 875.00, 'TARJETA'),
(558, 204, '2023-10-22', 646.77, 'EFECTIVO'),
(559, 204, '2024-04-17', 646.77, 'TRANSFERENCIA'),
(560, 205, '2025-05-22', 5700.00, 'TARJETA'),
(561, 206, '2023-01-14', 920.57, 'TARJETA'),
(562, 206, '2023-02-16', 920.57, 'EFECTIVO'),
(563, 206, '2023-05-14', 920.57, 'TRANSFERENCIA'),
(564, 206, '2023-06-20', 920.57, 'TARJETA'),
(565, 206, '2023-07-15', 920.57, 'TARJETA'),
(566, 206, '2023-08-16', 920.57, 'TRANSFERENCIA'),
(567, 206, '2023-09-20', 920.57, 'DOMICILIACION'),
(568, 206, '2023-11-16', 920.57, 'TRANSFERENCIA'),
(569, 206, '2023-12-19', 920.55, 'DOMICILIACION'),
(570, 207, '2025-09-15', 5650.00, 'TARJETA'),
(571, 207, '2026-03-16', 5650.00, 'TRANSFERENCIA'),
(572, 208, '2026-04-28', 10500.00, 'TARJETA'),
(573, 209, '2026-07-04', 516.67, 'DOMICILIACION'),
(574, 209, '2026-08-05', 516.67, 'EFECTIVO'),
(575, 209, '2026-09-06', 516.67, 'TARJETA'),
(576, 209, '2026-10-07', 516.67, 'TRANSFERENCIA'),
(577, 209, '2026-11-03', 516.67, 'TRANSFERENCIA'),
(578, 210, '2023-07-09', 8100.00, 'TRANSFERENCIA'),
(579, 211, '2025-10-11', 675.00, 'DOMICILIACION'),
(580, 211, '2025-11-07', 675.00, 'TARJETA'),
(581, 211, '2025-12-06', 675.00, 'TRANSFERENCIA'),
(582, 211, '2026-01-06', 675.00, 'TRANSFERENCIA'),
(583, 211, '2026-02-11', 675.00, 'TRANSFERENCIA'),
(584, 211, '2026-03-09', 675.00, 'TRANSFERENCIA'),
(585, 211, '2026-04-06', 675.00, 'EFECTIVO'),
(586, 211, '2026-05-06', 675.00, 'TARJETA'),
(587, 211, '2026-06-06', 675.00, 'TRANSFERENCIA'),
(588, 211, '2026-07-06', 675.00, 'TRANSFERENCIA'),
(589, 211, '2026-08-09', 675.00, 'TRANSFERENCIA'),
(590, 211, '2026-09-11', 675.00, 'DOMICILIACION'),
(591, 212, '2026-08-24', 3174.98, 'TARJETA'),
(592, 213, '2026-07-02', 1125.00, 'DOMICILIACION'),
(593, 213, '2026-08-02', 1125.00, 'TARJETA'),
(594, 213, '2026-09-06', 1125.00, 'TRANSFERENCIA'),
(595, 213, '2026-10-05', 1125.00, 'TRANSFERENCIA'),
(596, 213, '2026-11-06', 1125.00, 'DOMICILIACION'),
(597, 214, '2025-07-10', 3750.00, 'EFECTIVO'),
(598, 215, '2024-10-23', 10500.00, 'TARJETA'),
(599, 216, '2024-08-18', 11100.00, 'TARJETA'),
(600, 217, '2024-07-06', 9900.00, 'TRANSFERENCIA'),
(601, 218, '2024-06-22', 775.00, 'DOMICILIACION'),
(602, 218, '2024-09-19', 775.00, 'DOMICILIACION'),
(603, 218, '2024-12-21', 775.00, 'TARJETA'),
(604, 218, '2025-03-21', 775.00, 'TARJETA'),
(605, 219, '2025-09-08', 4125.00, 'DOMICILIACION'),
(606, 219, '2025-12-14', 4125.00, 'TRANSFERENCIA'),
(607, 219, '2026-03-13', 4125.00, 'TRANSFERENCIA'),
(608, 219, '2026-06-09', 4125.00, 'DOMICILIACION'),
(609, 220, '2025-07-11', 11300.00, 'TARJETA'),
(610, 221, '2024-08-30', 3700.00, 'TRANSFERENCIA'),
(611, 222, '2026-06-27', 3527.97, 'TRANSFERENCIA'),
(612, 223, '2025-07-27', 3700.00, 'TARJETA'),
(613, 224, '2024-01-11', 11400.00, 'TRANSFERENCIA'),
(614, 225, '2023-09-24', 4500.00, 'EFECTIVO'),
(615, 226, '2025-12-09', 2025.00, 'TRANSFERENCIA'),
(616, 226, '2026-03-10', 2025.00, 'DOMICILIACION'),
(617, 226, '2026-06-15', 2025.00, 'TRANSFERENCIA'),
(618, 226, '2026-09-13', 2025.00, 'TRANSFERENCIA'),
(619, 227, '2026-04-16', 14200.00, 'TRANSFERENCIA'),
(620, 228, '2023-10-28', 3053.43, 'EFECTIVO'),
(621, 228, '2024-01-31', 3053.43, 'TARJETA'),
(622, 228, '2024-04-28', 3053.43, 'DOMICILIACION'),
(623, 228, '2024-07-31', 3053.41, 'DOMICILIACION'),
(624, 229, '2026-08-17', 375.00, 'TRANSFERENCIA'),
(625, 229, '2026-09-19', 375.00, 'EFECTIVO'),
(626, 229, '2026-10-17', 375.00, 'TARJETA'),
(627, 229, '2026-11-21', 375.00, 'DOMICILIACION'),
(628, 230, '2024-11-09', 675.00, 'TARJETA'),
(629, 230, '2024-12-09', 675.00, 'TRANSFERENCIA'),
(630, 230, '2025-01-06', 675.00, 'TARJETA'),
(631, 230, '2025-02-10', 675.00, 'TARJETA'),
(632, 230, '2025-03-06', 675.00, 'TRANSFERENCIA'),
(633, 230, '2025-04-09', 675.00, 'TARJETA'),
(634, 230, '2025-05-08', 675.00, 'DOMICILIACION'),
(635, 230, '2025-06-10', 675.00, 'TRANSFERENCIA'),
(636, 230, '2025-08-07', 675.00, 'TRANSFERENCIA'),
(637, 230, '2025-09-07', 675.00, 'DOMICILIACION'),
(638, 230, '2025-10-10', 675.00, 'DOMICILIACION'),
(639, 231, '2024-12-28', 2475.00, 'TARJETA'),
(640, 231, '2025-03-31', 2475.00, 'DOMICILIACION'),
(641, 231, '2025-06-28', 2475.00, 'DOMICILIACION'),
(642, 231, '2025-10-04', 2475.00, 'TRANSFERENCIA'),
(643, 232, '2025-02-15', 2911.10, 'TARJETA'),
(644, 233, '2026-07-16', 1050.00, 'TARJETA'),
(645, 233, '2026-10-16', 1050.00, 'TARJETA'),
(646, 234, '2026-08-12', 675.00, 'DOMICILIACION'),
(647, 234, '2026-09-09', 675.00, 'TARJETA'),
(648, 234, '2026-10-08', 675.00, 'TRANSFERENCIA'),
(649, 234, '2026-11-07', 675.00, 'DOMICILIACION'),
(650, 235, '2023-10-06', 291.67, 'TRANSFERENCIA'),
(651, 235, '2023-11-04', 291.67, 'TARJETA'),
(652, 235, '2023-12-03', 291.67, 'DOMICILIACION'),
(653, 235, '2024-01-02', 291.67, 'DOMICILIACION'),
(654, 235, '2024-02-05', 291.67, 'TARJETA'),
(655, 235, '2024-03-04', 291.67, 'TRANSFERENCIA'),
(656, 235, '2024-04-07', 291.67, 'TRANSFERENCIA'),
(657, 235, '2024-05-07', 291.67, 'DOMICILIACION'),
(658, 235, '2024-06-08', 291.67, 'DOMICILIACION'),
(659, 235, '2024-07-05', 291.67, 'DOMICILIACION'),
(660, 235, '2024-08-07', 291.67, 'TARJETA'),
(661, 235, '2024-09-04', 291.63, 'TARJETA'),
(662, 236, '2026-08-29', 3825.00, 'DOMICILIACION'),
(663, 237, '2025-01-20', 2495.69, 'TARJETA'),
(664, 238, '2025-09-19', 291.67, 'TARJETA'),
(665, 238, '2025-11-18', 291.67, 'TRANSFERENCIA'),
(666, 238, '2025-12-19', 291.67, 'TARJETA'),
(667, 238, '2026-01-24', 291.67, 'DOMICILIACION'),
(668, 238, '2026-03-24', 291.67, 'DOMICILIACION'),
(669, 238, '2026-04-21', 291.67, 'DOMICILIACION'),
(670, 238, '2026-05-22', 291.67, 'TARJETA'),
(671, 238, '2026-06-20', 291.67, 'TRANSFERENCIA'),
(672, 238, '2026-07-23', 291.67, 'DOMICILIACION'),
(673, 238, '2026-08-20', 291.63, 'DOMICILIACION'),
(674, 239, '2024-07-02', 2250.00, 'TARJETA'),
(675, 239, '2025-01-05', 2250.00, 'TRANSFERENCIA'),
(676, 240, '2025-09-23', 2025.00, 'EFECTIVO'),
(677, 240, '2025-12-26', 2025.00, 'TARJETA'),
(678, 240, '2026-03-24', 2025.00, 'DOMICILIACION'),
(679, 240, '2026-06-24', 2025.00, 'TARJETA'),
(680, 241, '2025-03-31', 4500.00, 'TARJETA'),
(681, 242, '2024-07-04', 26800.00, 'TARJETA'),
(682, 243, '2023-03-07', 625.00, 'TRANSFERENCIA'),
(683, 243, '2023-04-08', 625.00, 'TRANSFERENCIA'),
(684, 243, '2023-05-06', 625.00, 'TRANSFERENCIA'),
(685, 243, '2023-06-03', 625.00, 'DOMICILIACION'),
(686, 243, '2023-07-06', 625.00, 'DOMICILIACION'),
(687, 243, '2023-08-03', 625.00, 'TARJETA'),
(688, 243, '2023-09-03', 625.00, 'TARJETA'),
(689, 243, '2023-10-04', 625.00, 'TRANSFERENCIA'),
(690, 243, '2023-11-03', 625.00, 'TARJETA'),
(691, 243, '2023-12-04', 625.00, 'DOMICILIACION'),
(692, 243, '2024-01-03', 625.00, 'TRANSFERENCIA'),
(693, 244, '2023-11-30', 6250.00, 'TARJETA'),
(694, 244, '2024-06-01', 6250.00, 'TRANSFERENCIA'),
(695, 245, '2024-03-14', 7650.00, 'EFECTIVO'),
(696, 245, '2024-09-10', 7650.00, 'TRANSFERENCIA'),
(697, 246, '2023-12-30', 4500.00, 'TRANSFERENCIA'),
(698, 247, '2025-04-08', 4626.52, 'TRANSFERENCIA'),
(699, 248, '2025-01-16', 3100.00, 'TRANSFERENCIA'),
(700, 248, '2025-07-16', 3100.00, 'TRANSFERENCIA'),
(701, 249, '2026-09-01', 2025.00, 'DOMICILIACION'),
(702, 250, '2025-09-20', 2025.00, 'TARJETA'),
(703, 250, '2025-12-24', 2025.00, 'TRANSFERENCIA'),
(704, 250, '2026-03-21', 2025.00, 'TARJETA'),
(705, 250, '2026-06-18', 2025.00, 'TRANSFERENCIA'),
(706, 251, '2025-05-09', 3375.00, 'DOMICILIACION'),
(707, 251, '2025-08-07', 3375.00, 'DOMICILIACION'),
(708, 251, '2025-11-10', 3375.00, 'TARJETA'),
(709, 251, '2026-02-10', 3375.00, 'DOMICILIACION'),
(710, 252, '2025-04-14', 13500.00, 'TARJETA'),
(711, 253, '2023-03-05', 5650.00, 'TRANSFERENCIA'),
(712, 253, '2023-09-05', 5650.00, 'TARJETA'),
(713, 254, '2025-04-29', 3300.00, 'EFECTIVO'),
(714, 255, '2026-09-13', 1550.00, 'TRANSFERENCIA'),
(715, 256, '2024-07-12', 3950.00, 'TRANSFERENCIA'),
(716, 256, '2024-10-14', 3950.00, 'TARJETA'),
(717, 256, '2025-01-15', 3950.00, 'DOMICILIACION'),
(718, 256, '2025-04-15', 3950.00, 'DOMICILIACION'),
(719, 257, '2025-08-06', 11300.00, 'EFECTIVO'),
(720, 258, '2025-05-27', 3500.00, 'TARJETA'),
(721, 259, '2026-06-03', 4500.00, 'TARJETA'),
(722, 260, '2025-10-24', 6250.00, 'TRANSFERENCIA'),
(723, 260, '2026-04-20', 6250.00, 'TARJETA'),
(724, 261, '2024-07-01', 4050.00, 'TRANSFERENCIA'),
(725, 261, '2025-01-02', 4050.00, 'TRANSFERENCIA'),
(726, 262, '2024-12-15', 4125.00, 'TARJETA'),
(727, 262, '2025-03-16', 4125.00, 'TRANSFERENCIA'),
(728, 262, '2025-06-15', 4125.00, 'TRANSFERENCIA'),
(729, 262, '2025-09-10', 4125.00, 'DOMICILIACION'),
(730, 263, '2025-04-13', 11024.03, 'TARJETA'),
(731, 263, '2025-07-17', 11024.03, 'EFECTIVO'),
(732, 263, '2025-10-13', 11024.03, 'TARJETA'),
(733, 263, '2026-01-17', 11024.03, 'TRANSFERENCIA'),
(734, 264, '2023-06-06', 516.67, 'TARJETA'),
(735, 264, '2023-07-08', 516.67, 'TRANSFERENCIA'),
(736, 264, '2023-08-09', 516.67, 'TARJETA'),
(737, 264, '2023-09-05', 516.67, 'TRANSFERENCIA'),
(738, 264, '2023-10-06', 516.67, 'DOMICILIACION'),
(739, 264, '2023-11-06', 516.67, 'TRANSFERENCIA'),
(740, 264, '2024-01-03', 516.67, 'TRANSFERENCIA'),
(741, 264, '2024-02-03', 516.67, 'TRANSFERENCIA'),
(742, 264, '2024-03-09', 516.67, 'EFECTIVO'),
(743, 264, '2024-04-04', 516.67, 'EFECTIVO'),
(744, 264, '2024-05-04', 516.63, 'DOMICILIACION'),
(745, 265, '2023-09-12', 9000.00, 'TRANSFERENCIA'),
(746, 266, '2026-04-07', 16500.00, 'TRANSFERENCIA'),
(747, 267, '2023-08-23', 2850.00, 'DOMICILIACION'),
(748, 267, '2023-11-26', 2850.00, 'DOMICILIACION'),
(749, 267, '2024-02-26', 2850.00, 'EFECTIVO'),
(750, 267, '2024-05-24', 2850.00, 'DOMICILIACION'),
(751, 268, '2026-07-27', 20200.00, 'TRANSFERENCIA'),
(752, 269, '2025-01-30', 9000.00, 'TARJETA'),
(753, 270, '2023-02-12', 892.43, 'DOMICILIACION'),
(754, 270, '2023-03-12', 892.43, 'TRANSFERENCIA'),
(755, 270, '2023-05-10', 892.43, 'TARJETA'),
(756, 270, '2023-06-10', 892.43, 'TARJETA'),
(757, 270, '2023-07-10', 892.43, 'DOMICILIACION'),
(758, 270, '2023-08-11', 892.43, 'TARJETA'),
(759, 270, '2023-09-11', 892.43, 'DOMICILIACION'),
(760, 270, '2023-10-11', 892.43, 'DOMICILIACION'),
(761, 270, '2023-11-14', 892.43, 'DOMICILIACION'),
(762, 270, '2023-12-12', 892.43, 'TARJETA'),
(763, 270, '2024-01-12', 892.48, 'DOMICILIACION'),
(764, 271, '2026-06-24', 3100.00, 'TRANSFERENCIA'),
(765, 272, '2026-06-24', 3500.00, 'TRANSFERENCIA'),
(766, 273, '2026-04-11', 4950.00, 'TRANSFERENCIA'),
(767, 273, '2026-10-07', 4950.00, 'EFECTIVO'),
(768, 274, '2026-09-11', 1125.00, 'TARJETA'),
(769, 275, '2023-02-07', 10200.00, 'TARJETA'),
(770, 276, '2025-08-28', 20200.00, 'TRANSFERENCIA'),
(771, 277, '2024-08-01', 6800.00, 'EFECTIVO'),
(772, 277, '2025-01-31', 6800.00, 'TARJETA'),
(773, 278, '2023-03-07', 1375.00, 'EFECTIVO'),
(774, 278, '2023-04-07', 1375.00, 'TARJETA'),
(775, 278, '2023-05-12', 1375.00, 'TARJETA'),
(776, 278, '2023-06-07', 1375.00, 'DOMICILIACION'),
(777, 278, '2023-07-09', 1375.00, 'DOMICILIACION'),
(778, 278, '2023-08-11', 1375.00, 'TRANSFERENCIA'),
(779, 278, '2023-09-13', 1375.00, 'TRANSFERENCIA'),
(780, 278, '2023-10-09', 1375.00, 'TARJETA'),
(781, 278, '2023-11-13', 1375.00, 'TRANSFERENCIA'),
(782, 278, '2023-12-09', 1375.00, 'TARJETA'),
(783, 278, '2024-01-08', 1375.00, 'TARJETA'),
(784, 278, '2024-02-09', 1375.00, 'TRANSFERENCIA'),
(785, 279, '2023-04-01', 15300.00, 'TARJETA'),
(786, 280, '2024-11-18', 16500.00, 'TRANSFERENCIA'),
(787, 281, '2025-03-03', 350.00, 'DOMICILIACION'),
(788, 281, '2025-04-01', 350.00, 'TRANSFERENCIA'),
(789, 281, '2025-05-01', 350.00, 'DOMICILIACION'),
(790, 281, '2025-05-28', 350.00, 'DOMICILIACION'),
(791, 281, '2025-06-30', 350.00, 'TRANSFERENCIA'),
(792, 281, '2025-08-02', 350.00, 'DOMICILIACION'),
(793, 281, '2025-08-30', 350.00, 'DOMICILIACION'),
(794, 281, '2025-10-01', 350.00, 'TARJETA'),
(795, 281, '2025-11-30', 350.00, 'TARJETA'),
(796, 281, '2025-12-28', 350.00, 'TARJETA'),
(797, 281, '2026-01-27', 350.00, 'TARJETA'),
(798, 282, '2026-05-10', 3100.00, 'TRANSFERENCIA'),
(799, 282, '2026-11-11', 3100.00, 'TRANSFERENCIA'),
(800, 283, '2023-08-15', 13500.00, 'TRANSFERENCIA'),
(801, 284, '2025-03-15', 675.00, 'TRANSFERENCIA'),
(802, 284, '2025-04-16', 675.00, 'TRANSFERENCIA'),
(803, 284, '2025-05-17', 675.00, 'TARJETA'),
(804, 284, '2025-06-15', 675.00, 'TARJETA'),
(805, 284, '2025-07-13', 675.00, 'TARJETA'),
(806, 284, '2025-08-15', 675.00, 'TARJETA'),
(807, 284, '2025-09-15', 675.00, 'DOMICILIACION'),
(808, 284, '2025-10-14', 675.00, 'TRANSFERENCIA'),
(809, 284, '2025-11-15', 675.00, 'DOMICILIACION'),
(810, 284, '2025-12-19', 675.00, 'TRANSFERENCIA'),
(811, 284, '2026-01-15', 675.00, 'DOMICILIACION'),
(812, 284, '2026-02-18', 675.00, 'TARJETA'),
(813, 285, '2026-05-29', 8100.00, 'TARJETA'),
(814, 286, '2023-07-07', 4259.01, 'TRANSFERENCIA'),
(815, 286, '2023-10-05', 4259.01, 'TRANSFERENCIA'),
(816, 286, '2024-01-07', 4259.01, 'TARJETA'),
(817, 286, '2024-04-06', 4259.02, 'DOMICILIACION'),
(818, 287, '2025-10-14', 7260.14, 'TARJETA'),
(819, 288, '2024-08-25', 4950.00, 'EFECTIVO'),
(820, 288, '2025-02-27', 4950.00, 'EFECTIVO'),
(821, 289, '2024-06-26', 600.00, 'DOMICILIACION'),
(822, 289, '2024-07-24', 600.00, 'TARJETA'),
(823, 289, '2024-09-24', 600.00, 'TRANSFERENCIA'),
(824, 289, '2024-10-26', 600.00, 'EFECTIVO'),
(825, 289, '2024-11-22', 600.00, 'EFECTIVO'),
(826, 289, '2024-12-23', 600.00, 'DOMICILIACION'),
(827, 289, '2025-01-21', 600.00, 'TARJETA'),
(828, 289, '2025-02-21', 600.00, 'TRANSFERENCIA'),
(829, 289, '2025-03-26', 600.00, 'TRANSFERENCIA'),
(830, 289, '2025-04-24', 600.00, 'TARJETA'),
(831, 289, '2025-05-21', 600.00, 'TARJETA'),
(832, 290, '2026-06-04', 258.33, 'DOMICILIACION'),
(833, 290, '2026-07-08', 258.33, 'TARJETA'),
(834, 290, '2026-08-04', 258.33, 'TARJETA'),
(835, 290, '2026-09-05', 258.33, 'DOMICILIACION'),
(836, 290, '2026-10-06', 258.33, 'EFECTIVO'),
(837, 290, '2026-11-03', 258.33, 'TARJETA'),
(838, 291, '2026-05-14', 3950.00, 'DOMICILIACION'),
(839, 291, '2026-08-15', 3950.00, 'TARJETA'),
(840, 291, '2026-11-17', 3950.00, 'EFECTIVO'),
(841, 292, '2023-05-29', 1125.00, 'TARJETA'),
(842, 292, '2023-08-30', 1125.00, 'TRANSFERENCIA'),
(843, 292, '2023-11-30', 1125.00, 'TRANSFERENCIA'),
(844, 292, '2024-02-28', 1125.00, 'EFECTIVO'),
(845, 293, '2023-11-17', 3037.74, 'TRANSFERENCIA'),
(846, 293, '2024-05-22', 3037.73, 'TARJETA'),
(847, 294, '2024-05-20', 3000.00, 'TARJETA'),
(848, 295, '2023-06-19', 2925.00, 'DOMICILIACION'),
(849, 295, '2023-09-24', 2925.00, 'TRANSFERENCIA'),
(850, 295, '2023-12-21', 2925.00, 'DOMICILIACION'),
(851, 295, '2024-03-22', 2925.00, 'TRANSFERENCIA'),
(852, 296, '2024-08-11', 875.00, 'DOMICILIACION'),
(853, 296, '2024-11-11', 875.00, 'TRANSFERENCIA'),
(854, 296, '2025-05-11', 875.00, 'DOMICILIACION'),
(855, 297, '2024-10-27', 2025.00, 'TARJETA'),
(856, 297, '2025-01-30', 2025.00, 'DOMICILIACION'),
(857, 297, '2025-04-28', 2025.00, 'TRANSFERENCIA'),
(858, 297, '2025-07-25', 2025.00, 'TRANSFERENCIA'),
(859, 298, '2026-08-04', 1375.00, 'EFECTIVO'),
(860, 298, '2026-09-03', 1375.00, 'TARJETA'),
(861, 298, '2026-10-07', 1375.00, 'TRANSFERENCIA'),
(862, 298, '2026-11-02', 1375.00, 'TRANSFERENCIA'),
(863, 299, '2024-08-09', 2475.00, 'TARJETA'),
(864, 299, '2024-11-13', 2475.00, 'DOMICILIACION'),
(865, 299, '2025-02-10', 2475.00, 'TRANSFERENCIA'),
(866, 299, '2025-05-11', 2475.00, 'DOMICILIACION'),
(867, 300, '2024-09-16', 9068.77, 'TARJETA'),
(868, 300, '2024-12-21', 9068.77, 'TRANSFERENCIA'),
(869, 300, '2025-06-19', 9068.75, 'TRANSFERENCIA'),
(870, 301, '2026-10-15', 1850.00, 'EFECTIVO'),
(871, 302, '2026-10-12', 11300.00, 'TRANSFERENCIA'),
(872, 303, '2024-10-15', 7500.00, 'TARJETA'),
(873, 304, '2025-03-29', 675.00, 'DOMICILIACION'),
(874, 304, '2025-04-28', 675.00, 'TRANSFERENCIA'),
(875, 304, '2025-06-02', 675.00, 'DOMICILIACION'),
(876, 304, '2025-06-30', 675.00, 'DOMICILIACION'),
(877, 304, '2025-07-28', 675.00, 'TARJETA'),
(878, 304, '2025-09-02', 675.00, 'EFECTIVO'),
(879, 304, '2025-10-03', 675.00, 'TRANSFERENCIA'),
(880, 304, '2025-11-02', 675.00, 'TRANSFERENCIA'),
(881, 304, '2025-11-30', 675.00, 'TRANSFERENCIA'),
(882, 304, '2025-12-28', 675.00, 'TRANSFERENCIA'),
(883, 304, '2026-02-03', 675.00, 'TRANSFERENCIA'),
(884, 304, '2026-03-01', 675.00, 'TRANSFERENCIA'),
(885, 305, '2025-12-22', 625.00, 'EFECTIVO'),
(886, 305, '2026-01-25', 625.00, 'TARJETA'),
(887, 305, '2026-02-25', 625.00, 'TRANSFERENCIA'),
(888, 305, '2026-03-26', 625.00, 'TRANSFERENCIA'),
(889, 305, '2026-04-23', 625.00, 'DOMICILIACION'),
(890, 305, '2026-05-22', 625.00, 'DOMICILIACION'),
(891, 306, '2025-10-30', 975.00, 'TARJETA'),
(892, 306, '2025-11-29', 975.00, 'TRANSFERENCIA'),
(893, 306, '2025-12-24', 975.00, 'DOMICILIACION'),
(894, 306, '2026-01-30', 975.00, 'TRANSFERENCIA'),
(895, 306, '2026-02-28', 975.00, 'TARJETA'),
(896, 306, '2026-03-26', 975.00, 'TRANSFERENCIA'),
(897, 306, '2026-04-24', 975.00, 'TARJETA'),
(898, 306, '2026-05-28', 975.00, 'TARJETA'),
(899, 306, '2026-06-26', 975.00, 'TARJETA'),
(900, 306, '2026-07-28', 975.00, 'DOMICILIACION'),
(901, 306, '2026-09-28', 975.00, 'DOMICILIACION'),
(902, 308, '2025-03-19', 3500.00, 'TARJETA'),
(903, 309, '2023-12-05', 16500.00, 'EFECTIVO'),
(904, 310, '2026-01-13', 15300.00, 'TRANSFERENCIA'),
(905, 311, '2026-09-24', 3100.00, 'TRANSFERENCIA'),
(906, 312, '2023-03-23', 5826.64, 'TARJETA'),
(907, 312, '2023-09-22', 5826.63, 'TARJETA'),
(908, 313, '2026-01-23', 2025.00, 'DOMICILIACION'),
(909, 313, '2026-04-21', 2025.00, 'TRANSFERENCIA'),
(910, 313, '2026-07-17', 2025.00, 'TRANSFERENCIA'),
(911, 313, '2026-10-21', 2025.00, 'DOMICILIACION'),
(912, 314, '2025-11-22', 3600.00, 'TRANSFERENCIA'),
(913, 314, '2026-05-21', 3600.00, 'TRANSFERENCIA'),
(914, 315, '2024-05-15', 2825.00, 'EFECTIVO'),
(915, 315, '2024-08-15', 2825.00, 'EFECTIVO'),
(916, 315, '2024-11-15', 2825.00, 'TRANSFERENCIA'),
(917, 315, '2025-02-12', 2825.00, 'TRANSFERENCIA'),
(918, 316, '2023-07-31', 7200.00, 'TARJETA'),
(919, 317, '2025-12-29', 1125.00, 'TARJETA'),
(920, 317, '2026-03-27', 1125.00, 'TARJETA'),
(921, 317, '2026-06-29', 1125.00, 'TRANSFERENCIA'),
(922, 318, '2024-12-10', 10500.00, 'TRANSFERENCIA'),
(923, 319, '2026-01-27', 1550.00, 'TRANSFERENCIA'),
(924, 319, '2026-07-25', 1550.00, 'EFECTIVO'),
(925, 320, '2026-10-05', 8100.00, 'TRANSFERENCIA'),
(926, 321, '2026-05-17', 11300.00, 'TRANSFERENCIA'),
(927, 322, '2023-09-06', 815.43, 'TARJETA'),
(928, 322, '2023-12-04', 815.43, 'TRANSFERENCIA'),
(929, 322, '2024-03-03', 815.43, 'TARJETA'),
(930, 322, '2024-06-06', 815.42, 'TARJETA'),
(931, 323, '2025-12-14', 2025.00, 'TRANSFERENCIA'),
(932, 323, '2026-03-19', 2025.00, 'TRANSFERENCIA'),
(933, 323, '2026-06-17', 2025.00, 'DOMICILIACION'),
(934, 323, '2026-09-17', 2025.00, 'TARJETA'),
(935, 324, '2025-10-09', 2100.00, 'TRANSFERENCIA'),
(936, 325, '2026-10-29', 323.70, 'TRANSFERENCIA'),
(937, 326, '2025-10-29', 1988.07, 'TRANSFERENCIA'),
(938, 327, '2025-04-25', 3125.00, 'TRANSFERENCIA'),
(939, 327, '2025-07-22', 3125.00, 'TARJETA'),
(940, 327, '2025-10-23', 3125.00, 'EFECTIVO'),
(941, 327, '2026-01-26', 3125.00, 'DOMICILIACION'),
(942, 328, '2026-08-20', 3125.00, 'TARJETA'),
(943, 328, '2026-11-18', 3125.00, 'EFECTIVO'),
(944, 329, '2025-05-19', 15300.00, 'TARJETA'),
(945, 330, '2023-02-09', 3350.48, 'TRANSFERENCIA'),
(946, 330, '2023-08-15', 3350.47, 'EFECTIVO'),
(947, 331, '2025-07-03', 8100.00, 'TARJETA'),
(948, 332, '2026-07-10', 3500.00, 'TRANSFERENCIA'),
(949, 333, '2026-04-30', 3100.00, 'TRANSFERENCIA'),
(950, 334, '2026-07-05', 3750.00, 'TRANSFERENCIA'),
(951, 335, '2024-10-20', 2475.00, 'TARJETA'),
(952, 335, '2025-01-22', 2475.00, 'TRANSFERENCIA'),
(953, 335, '2025-04-21', 2475.00, 'DOMICILIACION'),
(954, 335, '2025-07-21', 2475.00, 'TRANSFERENCIA'),
(955, 336, '2025-05-12', 3000.00, 'TARJETA'),
(956, 337, '2026-06-09', 1125.00, 'DOMICILIACION'),
(957, 337, '2026-09-07', 1125.00, 'TRANSFERENCIA'),
(958, 338, '2025-07-22', 1850.00, 'EFECTIVO'),
(959, 338, '2026-01-22', 1850.00, 'EFECTIVO'),
(960, 339, '2026-02-21', 14200.00, 'TARJETA'),
(961, 340, '2026-01-17', 1650.00, 'TRANSFERENCIA'),
(962, 340, '2026-07-22', 1650.00, 'TRANSFERENCIA'),
(963, 341, '2023-08-17', 941.67, 'DOMICILIACION'),
(964, 341, '2023-09-23', 941.67, 'DOMICILIACION'),
(965, 341, '2023-10-20', 941.67, 'TRANSFERENCIA'),
(966, 341, '2023-11-23', 941.67, 'DOMICILIACION'),
(967, 341, '2023-12-17', 941.67, 'TRANSFERENCIA'),
(968, 341, '2024-01-19', 941.67, 'TRANSFERENCIA'),
(969, 341, '2024-02-20', 941.67, 'TARJETA'),
(970, 341, '2024-03-20', 941.67, 'EFECTIVO'),
(971, 341, '2024-05-19', 941.67, 'TRANSFERENCIA'),
(972, 341, '2024-06-21', 941.67, 'TARJETA'),
(973, 341, '2024-07-18', 941.63, 'TRANSFERENCIA'),
(974, 342, '2026-03-02', 875.00, 'TARJETA'),
(975, 342, '2026-05-26', 875.00, 'DOMICILIACION'),
(976, 342, '2026-08-27', 875.00, 'TRANSFERENCIA'),
(977, 343, '2024-07-20', 8100.00, 'TARJETA'),
(978, 344, '2025-12-06', 22200.00, 'EFECTIVO'),
(979, 345, '2026-05-17', 2475.00, 'TRANSFERENCIA'),
(980, 345, '2026-08-17', 2475.00, 'DOMICILIACION'),
(981, 345, '2026-11-17', 2475.00, 'TRANSFERENCIA'),
(982, 346, '2024-05-12', 3400.00, 'DOMICILIACION'),
(983, 346, '2024-08-10', 3400.00, 'TARJETA'),
(984, 346, '2024-11-12', 3400.00, 'TRANSFERENCIA'),
(985, 346, '2025-02-10', 3400.00, 'DOMICILIACION'),
(986, 347, '2024-10-09', 3300.00, 'TRANSFERENCIA'),
(987, 348, '2026-07-12', 3375.00, 'TRANSFERENCIA'),
(988, 348, '2026-10-13', 3375.00, 'DOMICILIACION'),
(989, 349, '2026-03-16', 3500.00, 'EFECTIVO'),
(990, 350, '2025-10-24', 8100.00, 'TRANSFERENCIA'),
(991, 351, '2025-11-17', 4050.00, 'TRANSFERENCIA'),
(992, 351, '2026-05-20', 4050.00, 'TARJETA'),
(993, 352, '2024-12-31', 3300.00, 'TRANSFERENCIA'),
(994, 353, '2025-03-28', 5650.00, 'TRANSFERENCIA'),
(995, 353, '2025-10-04', 5650.00, 'TARJETA'),
(996, 354, '2025-05-30', 2618.65, 'TARJETA'),
(997, 355, '2025-08-12', 875.00, 'TARJETA'),
(998, 355, '2025-09-14', 875.00, 'DOMICILIACION'),
(999, 355, '2025-10-13', 875.00, 'TRANSFERENCIA'),
(1000, 355, '2025-11-14', 875.00, 'DOMICILIACION'),
(1001, 355, '2025-12-12', 875.00, 'DOMICILIACION'),
(1002, 355, '2026-01-10', 875.00, 'EFECTIVO'),
(1003, 355, '2026-02-14', 875.00, 'TRANSFERENCIA'),
(1004, 355, '2026-03-15', 875.00, 'TRANSFERENCIA'),
(1005, 355, '2026-04-15', 875.00, 'TARJETA'),
(1006, 355, '2026-05-11', 875.00, 'TARJETA'),
(1007, 355, '2026-06-14', 875.00, 'DOMICILIACION'),
(1008, 355, '2026-07-14', 875.00, 'TARJETA'),
(1009, 356, '2026-03-09', 2025.00, 'TRANSFERENCIA'),
(1010, 356, '2026-06-06', 2025.00, 'TARJETA'),
(1011, 356, '2026-09-11', 2025.00, 'TRANSFERENCIA'),
(1012, 357, '2024-12-02', 3100.00, 'TRANSFERENCIA'),
(1013, 358, '2026-09-16', 975.00, 'DOMICILIACION'),
(1014, 358, '2026-10-15', 975.00, 'TARJETA'),
(1015, 358, '2026-11-17', 975.00, 'DOMICILIACION'),
(1016, 359, '2026-05-02', 10100.00, 'TRANSFERENCIA'),
(1017, 359, '2026-10-30', 10100.00, 'TRANSFERENCIA'),
(1018, 360, '2025-10-25', 2250.00, 'TARJETA'),
(1019, 360, '2026-01-26', 2250.00, 'TARJETA'),
(1020, 360, '2026-04-27', 2250.00, 'TRANSFERENCIA'),
(1021, 360, '2026-07-29', 2250.00, 'TARJETA'),
(1022, 361, '2023-01-26', 22200.00, 'EFECTIVO'),
(1023, 362, '2025-06-16', 2825.00, 'DOMICILIACION'),
(1024, 362, '2025-09-16', 2825.00, 'EFECTIVO'),
(1025, 362, '2025-12-13', 2825.00, 'TRANSFERENCIA'),
(1026, 362, '2026-03-11', 2825.00, 'TRANSFERENCIA'),
(1027, 363, '2026-10-02', 675.00, 'DOMICILIACION'),
(1028, 363, '2026-10-28', 675.00, 'TARJETA'),
(1029, 364, '2024-05-14', 825.00, 'EFECTIVO'),
(1030, 364, '2024-06-19', 825.00, 'TRANSFERENCIA'),
(1031, 364, '2024-07-16', 825.00, 'DOMICILIACION'),
(1032, 364, '2024-08-14', 825.00, 'EFECTIVO'),
(1033, 364, '2024-09-16', 825.00, 'TRANSFERENCIA'),
(1034, 364, '2024-10-15', 825.00, 'DOMICILIACION'),
(1035, 364, '2024-11-17', 825.00, 'TRANSFERENCIA'),
(1036, 364, '2024-12-20', 825.00, 'TRANSFERENCIA'),
(1037, 364, '2025-01-19', 825.00, 'EFECTIVO'),
(1038, 364, '2025-02-15', 825.00, 'EFECTIVO'),
(1039, 364, '2025-03-16', 825.00, 'TRANSFERENCIA'),
(1040, 364, '2025-04-15', 825.00, 'TRANSFERENCIA'),
(1041, 365, '2026-04-11', 7200.00, 'TRANSFERENCIA'),
(1042, 366, '2025-01-16', 258.33, 'TARJETA'),
(1043, 366, '2025-02-16', 258.33, 'TRANSFERENCIA'),
(1044, 366, '2025-03-17', 258.33, 'TARJETA'),
(1045, 366, '2025-04-12', 258.33, 'TARJETA'),
(1046, 366, '2025-06-15', 258.33, 'DOMICILIACION'),
(1047, 366, '2025-07-16', 258.33, 'TARJETA'),
(1048, 366, '2025-08-11', 258.33, 'TARJETA'),
(1049, 366, '2025-09-15', 258.33, 'TRANSFERENCIA'),
(1050, 366, '2025-10-15', 258.33, 'TARJETA'),
(1051, 366, '2025-11-17', 258.33, 'TRANSFERENCIA'),
(1052, 366, '2025-12-12', 258.37, 'TARJETA'),
(1053, 367, '2026-02-26', 6700.00, 'DOMICILIACION'),
(1054, 367, '2026-05-27', 6700.00, 'TRANSFERENCIA'),
(1055, 367, '2026-08-29', 6700.00, 'TARJETA'),
(1056, 368, '2026-10-02', 941.67, 'TARJETA'),
(1057, 368, '2026-11-01', 941.67, 'DOMICILIACION'),
(1058, 369, '2026-09-24', 975.00, 'TRANSFERENCIA'),
(1059, 369, '2026-10-22', 975.00, 'TRANSFERENCIA'),
(1060, 369, '2026-11-19', 975.00, 'TARJETA'),
(1061, 370, '2024-08-16', 8100.00, 'TARJETA'),
(1062, 371, '2024-12-05', 1125.00, 'TRANSFERENCIA'),
(1063, 371, '2025-03-04', 1125.00, 'TRANSFERENCIA'),
(1064, 371, '2025-06-06', 1125.00, 'TARJETA'),
(1065, 371, '2025-09-06', 1125.00, 'TARJETA'),
(1066, 372, '2026-02-04', 4050.00, 'TRANSFERENCIA'),
(1067, 372, '2026-08-06', 4050.00, 'TARJETA'),
(1068, 373, '2026-07-29', 8250.00, 'TRANSFERENCIA'),
(1069, 374, '2025-05-29', 4125.00, 'TRANSFERENCIA'),
(1070, 374, '2025-08-27', 4125.00, 'DOMICILIACION'),
(1071, 374, '2025-12-02', 4125.00, 'DOMICILIACION'),
(1072, 374, '2026-03-04', 4125.00, 'EFECTIVO'),
(1073, 375, '2025-07-08', 12111.88, 'TARJETA'),
(1074, 375, '2026-01-07', 12111.87, 'EFECTIVO'),
(1075, 376, '2023-03-30', 1500.00, 'EFECTIVO'),
(1076, 376, '2023-09-29', 1500.00, 'TARJETA'),
(1077, 377, '2026-09-25', 3125.00, 'TARJETA'),
(1078, 378, '2026-07-28', 3300.00, 'TARJETA'),
(1079, 379, '2026-08-25', 4050.00, 'TRANSFERENCIA'),
(1080, 380, '2023-05-08', 8250.00, 'TRANSFERENCIA'),
(1081, 380, '2023-11-13', 8250.00, 'TRANSFERENCIA'),
(1082, 381, '2026-01-22', 143.71, 'DOMICILIACION'),
(1083, 381, '2026-02-22', 143.71, 'TRANSFERENCIA'),
(1084, 381, '2026-03-22', 143.71, 'DOMICILIACION'),
(1085, 381, '2026-04-19', 143.71, 'TRANSFERENCIA'),
(1086, 381, '2026-05-19', 143.71, 'DOMICILIACION'),
(1087, 381, '2026-06-19', 143.71, 'DOMICILIACION'),
(1088, 381, '2026-07-21', 143.71, 'TRANSFERENCIA'),
(1089, 381, '2026-08-21', 143.71, 'DOMICILIACION'),
(1090, 381, '2026-09-21', 143.71, 'EFECTIVO'),
(1091, 381, '2026-10-21', 143.71, 'TARJETA'),
(1092, 381, '2026-11-23', 143.71, 'TARJETA'),
(1093, 382, '2024-04-16', 11300.00, 'EFECTIVO'),
(1094, 383, '2025-10-24', 3375.00, 'TARJETA'),
(1095, 383, '2026-01-25', 3375.00, 'TRANSFERENCIA'),
(1096, 383, '2026-04-26', 3375.00, 'TARJETA'),
(1097, 383, '2026-07-26', 3375.00, 'TRANSFERENCIA'),
(1098, 384, '2024-08-15', 6750.00, 'TRANSFERENCIA'),
(1099, 384, '2025-02-11', 6750.00, 'TARJETA'),
(1100, 385, '2026-05-04', 941.67, 'DOMICILIACION'),
(1101, 385, '2026-05-30', 941.67, 'DOMICILIACION'),
(1102, 385, '2026-07-03', 941.67, 'TARJETA'),
(1103, 385, '2026-07-31', 941.67, 'DOMICILIACION'),
(1104, 385, '2026-09-03', 941.67, 'DOMICILIACION'),
(1105, 385, '2026-10-03', 941.67, 'TRANSFERENCIA'),
(1106, 385, '2026-11-02', 941.67, 'TARJETA'),
(1107, 386, '2025-12-05', 3300.00, 'TARJETA'),
(1108, 387, '2026-06-07', 2025.00, 'TRANSFERENCIA'),
(1109, 387, '2026-09-05', 2025.00, 'TRANSFERENCIA'),
(1110, 388, '2025-02-24', 4500.00, 'TRANSFERENCIA'),
(1111, 389, '2024-07-09', 4050.00, 'TRANSFERENCIA'),
(1112, 389, '2025-01-08', 4050.00, 'EFECTIVO'),
(1113, 390, '2024-10-28', 7200.00, 'EFECTIVO'),
(1114, 391, '2023-03-27', 2100.00, 'TARJETA'),
(1115, 393, '2024-02-28', 1316.67, 'TARJETA'),
(1116, 393, '2024-03-25', 1316.67, 'DOMICILIACION'),
(1117, 393, '2024-04-26', 1316.67, 'TARJETA'),
(1118, 393, '2024-05-27', 1316.67, 'TRANSFERENCIA'),
(1119, 393, '2024-06-27', 1316.67, 'DOMICILIACION'),
(1120, 393, '2024-07-22', 1316.67, 'TRANSFERENCIA'),
(1121, 393, '2024-08-28', 1316.67, 'TRANSFERENCIA'),
(1122, 393, '2024-09-22', 1316.67, 'TARJETA'),
(1123, 393, '2024-10-23', 1316.67, 'DOMICILIACION'),
(1124, 393, '2024-11-26', 1316.67, 'DOMICILIACION'),
(1125, 393, '2025-01-24', 1316.63, 'TARJETA'),
(1126, 394, '2023-11-12', 456.39, 'TARJETA'),
(1127, 394, '2024-02-10', 456.39, 'TARJETA'),
(1128, 394, '2024-05-08', 456.39, 'TRANSFERENCIA'),
(1129, 394, '2024-08-10', 456.37, 'DOMICILIACION'),
(1130, 395, '2026-01-15', 2825.00, 'EFECTIVO'),
(1131, 395, '2026-04-13', 2825.00, 'TARJETA'),
(1132, 395, '2026-07-15', 2825.00, 'EFECTIVO'),
(1133, 395, '2026-10-18', 2825.00, 'TRANSFERENCIA'),
(1134, 396, '2025-08-09', 11100.00, 'TARJETA'),
(1135, 396, '2026-02-08', 11100.00, 'TRANSFERENCIA'),
(1136, 397, '2024-11-07', 3151.96, 'EFECTIVO'),
(1137, 398, '2025-09-13', 8100.00, 'TARJETA'),
(1138, 399, '2026-08-24', 729.36, 'EFECTIVO'),
(1139, 400, '2026-09-22', 2022.55, 'TARJETA');

-- Siniestros (77 registros)
INSERT INTO siniestros (siniestro_id, poliza_id, tipo_id, ajustador_id, fecha_ocurrencia, fecha_reporte, monto_reclamado, monto_aprobado, estatus, descripcion) VALUES
(1, 275, 11, 6, '2023-05-05', '2023-05-05', 17850.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(2, 165, 4, 1, '2023-07-03', '2023-07-11', 30600.00, 26474.20, 'APROBADO', 'Responsabilidad civil por daños a terceros'),
(3, 40, 8, 4, '2023-07-29', '2023-08-03', 1900.00, 1741.28, 'PAGADO', 'Consultas y estudios de laboratorio'),
(4, 134, 3, 2, '2023-10-03', '2023-10-11', 4900.00, 4646.62, 'PAGADO', 'Robo de autopartes'),
(5, 264, 13, 6, '2023-10-13', '2023-10-14', 15700.00, 14249.78, 'PAGADO', 'Daños por lluvia/granizo/sismo'),
(6, 264, 13, 6, '2023-10-23', '2023-10-27', 186350.00, 167094.08, 'PAGADO', 'Daños por lluvia/granizo/sismo'),
(7, 170, 1, 1, '2023-11-14', '2023-11-18', 23150.00, 20677.35, 'PAGADO', 'Choque con otro vehículo'),
(8, 307, 1, 2, '2023-12-17', '2023-12-17', 37800.00, 33295.37, 'PAGADO', 'Choque con otro vehículo'),
(9, 244, 1, 2, '2024-01-22', '2024-01-25', 14650.00, 13580.97, 'PAGADO', 'Choque con otro vehículo'),
(10, 59, 1, 1, '2024-02-02', '2024-02-04', 34150.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(11, 380, 8, 4, '2024-02-04', '2024-02-09', 5850.00, 5272.96, 'PAGADO', 'Consultas y estudios de laboratorio'),
(12, 224, 1, 1, '2024-02-23', '2024-03-02', 19650.00, 18814.62, 'PAGADO', 'Choque con otro vehículo'),
(13, 34, 11, 6, '2024-04-18', '2024-04-20', 46950.00, 43155.13, 'PAGADO', 'Robo con violencia en casa habitación'),
(14, 47, 3, 1, '2024-05-06', '2024-05-12', 3950.00, 3539.71, 'PAGADO', 'Robo de autopartes'),
(15, 283, 8, 4, '2024-05-06', '2024-05-06', 2100.00, 1956.90, 'PAGADO', 'Consultas y estudios de laboratorio'),
(16, 107, 4, 1, '2024-05-16', '2024-05-20', 75700.00, 64192.09, 'PAGADO', 'Responsabilidad civil por daños a terceros'),
(17, 364, 1, 1, '2024-05-23', '2024-05-23', 18900.00, 17491.76, 'PAGADO', 'Choque con otro vehículo'),
(18, 65, 8, 5, '2024-06-07', '2024-06-07', 5350.00, 4681.49, 'PAGADO', 'Consultas y estudios de laboratorio'),
(19, 216, 11, 6, '2024-08-19', '2024-08-26', 77100.00, 71174.79, 'PAGADO', 'Robo con violencia en casa habitación'),
(20, 389, 8, 4, '2024-08-28', '2024-08-30', 5050.00, 4449.10, 'PAGADO', 'Consultas y estudios de laboratorio'),
(21, 218, 1, 2, '2024-09-17', '2024-09-20', 17050.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(22, 160, 1, 2, '2024-09-19', '2024-09-22', 34800.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(23, 56, 4, 1, '2024-09-24', '2024-09-25', 10300.00, 9747.22, 'PAGADO', 'Responsabilidad civil por daños a terceros'),
(24, 168, 13, 6, '2024-10-03', '2024-10-17', 70250.00, 63679.17, 'PAGADO', 'Daños por lluvia/granizo/sismo'),
(25, 108, 13, 6, '2024-10-23', '2024-10-23', 106700.00, 99084.29, 'PAGADO', 'Daños por lluvia/granizo/sismo'),
(26, 192, 6, 3, '2024-10-31', '2024-10-31', 500000.00, 484650.00, 'APROBADO', 'Fallecimiento por accidente'),
(27, 1, 1, 2, '2024-11-02', '2024-11-04', 18450.00, 15416.08, 'PAGADO', 'Choque con otro vehículo'),
(28, 77, 8, 5, '2024-11-27', '2024-11-28', 4100.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(29, 161, 1, 2, '2024-12-23', '2024-12-25', 24200.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(30, 139, 8, 4, '2025-01-12', '2025-01-15', 2350.00, 1952.78, 'PAGADO', 'Consultas y estudios de laboratorio'),
(31, 81, 8, 4, '2025-01-16', '2025-01-18', 2250.00, 1968.10, 'PAGADO', 'Consultas y estudios de laboratorio'),
(32, 245, 4, 2, '2025-01-19', '2025-01-20', 328500.00, 297969.21, 'PAGADO', 'Responsabilidad civil por daños a terceros'),
(33, 230, 3, 2, '2025-02-20', '2025-02-21', 8000.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(34, 167, 8, 5, '2025-02-24', '2025-02-26', 8250.00, 7285.74, 'PAGADO', 'Consultas y estudios de laboratorio'),
(35, 24, 4, 2, '2025-02-28', '2025-03-06', 23750.00, 21961.65, 'PAGADO', 'Responsabilidad civil por daños a terceros'),
(36, 214, 13, 6, '2025-04-17', '2025-04-17', 8750.00, 8031.54, 'PAGADO', 'Daños por lluvia/granizo/sismo'),
(37, 117, 3, 1, '2025-05-12', '2025-05-13', 4950.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(38, 158, 4, 2, '2025-06-03', '2025-06-17', 10450.00, 9722.00, 'PAGADO', 'Responsabilidad civil por daños a terceros'),
(39, 83, 1, 2, '2025-06-09', '2025-06-09', 41600.00, 36480.91, 'PAGADO', 'Choque con otro vehículo'),
(40, 66, 3, 2, '2025-06-12', '2025-06-20', 8100.00, 7281.87, 'PAGADO', 'Robo de autopartes'),
(41, 158, 1, 1, '2025-06-18', '2025-06-19', 23900.00, 22321.29, 'PAGADO', 'Choque con otro vehículo'),
(42, 7, 1, 1, '2025-07-18', '2025-07-23', 29500.00, 27599.02, 'PAGADO', 'Choque con otro vehículo'),
(43, 62, 3, 1, '2025-07-21', '2025-07-22', 6100.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(44, 161, 3, 1, '2025-08-04', '2025-08-05', 7950.00, 7153.73, 'PAGADO', 'Robo de autopartes'),
(45, 196, 9, 4, '2025-08-23', '2025-08-29', 127150.00, 113653.66, 'APROBADO', 'Intervención quirúrgica programada'),
(46, 66, 1, 1, '2025-09-02', '2025-09-07', 48150.00, 43375.40, 'PAGADO', 'Choque con otro vehículo'),
(47, 338, 1, 1, '2025-11-02', '2025-11-03', 47050.00, 41654.78, 'PAGADO', 'Choque con otro vehículo'),
(48, 284, 7, 5, '2025-11-11', '2025-11-14', 50000.00, 43605.00, 'PAGADO', 'Hospitalización por padecimiento cubierto'),
(49, 66, 3, 1, '2025-12-22', '2025-12-22', 8200.00, NULL, 'EN_REVISION', 'Robo de autopartes'),
(50, 11, 1, 1, '2026-01-05', '2026-01-07', 20050.00, 18361.79, 'PAGADO', 'Choque con otro vehículo'),
(51, 398, 3, 1, '2026-01-08', '2026-01-13', 6350.00, 5817.14, 'PAGADO', 'Robo de autopartes'),
(52, 135, 2, 2, '2026-01-28', '2026-01-29', 217800.00, 199171.57, 'PAGADO', 'Robo total del vehículo'),
(53, 220, 8, 4, '2026-02-07', '2026-02-09', 1250.00, 1090.91, 'PAGADO', 'Consultas y estudios de laboratorio'),
(54, 258, 1, 2, '2026-02-21', '2026-02-27', 34100.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(55, 187, 9, 5, '2026-03-12', '2026-03-12', 350600.00, 311886.75, 'PAGADO', 'Intervención quirúrgica programada'),
(56, 12, 1, 1, '2026-04-02', '2026-04-04', 40550.00, 36646.45, 'PAGADO', 'Choque con otro vehículo'),
(57, 396, 12, 6, '2026-04-12', '2026-04-28', 13750.00, 12810.67, 'PAGADO', 'Fuga de agua en instalación'),
(58, 340, 1, 1, '2026-04-24', '2026-04-24', 47650.00, 40462.00, 'APROBADO', 'Choque con otro vehículo'),
(59, 197, 4, 1, '2026-05-06', '2026-05-06', 48000.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(60, 276, 3, 1, '2026-05-19', '2026-05-21', 5250.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(61, 255, 1, 2, '2026-06-01', '2026-06-03', 23950.00, 20440.61, 'PAGADO', 'Choque con otro vehículo'),
(62, 290, 4, 1, '2026-06-20', '2026-06-22', 44950.00, NULL, 'EN_REVISION', 'Responsabilidad civil por daños a terceros'),
(63, 4, 9, 4, '2026-06-21', '2026-06-21', 187500.00, 167295.00, 'PAGADO', 'Intervención quirúrgica programada'),
(64, 74, 1, 2, '2026-06-26', '2026-07-06', 22900.00, 22044.18, 'PAGADO', 'Choque con otro vehículo'),
(65, 383, 8, 5, '2026-06-27', '2026-06-27', 2050.00, 1861.81, 'PAGADO', 'Consultas y estudios de laboratorio'),
(66, 387, 7, 4, '2026-07-01', '2026-07-03', 155100.00, 131577.53, 'PAGADO', 'Hospitalización por padecimiento cubierto'),
(67, 198, 1, 1, '2026-07-17', '2026-07-26', 19200.00, NULL, 'RECHAZADO', 'Rechazado: exclusión de cobertura o documentación insuficiente'),
(68, 337, 12, 6, '2026-07-21', '2026-07-23', 12500.00, 11504.50, 'PAGADO', 'Fuga de agua en instalación'),
(69, 136, 8, 5, '2026-08-04', '2026-08-05', 2250.00, 2039.39, 'PAGADO', 'Consultas y estudios de laboratorio'),
(70, 135, 1, 2, '2026-08-12', '2026-08-23', 70300.00, 65743.15, 'PAGADO', 'Choque con otro vehículo'),
(71, 367, 1, 1, '2026-08-19', '2026-08-23', 8350.00, NULL, 'EN_REVISION', 'Choque con otro vehículo'),
(72, 187, 8, 4, '2026-08-26', '2026-08-29', 1500.00, 1358.60, 'PAGADO', 'Consultas y estudios de laboratorio'),
(73, 41, 8, 5, '2026-09-11', '2026-09-16', 1200.00, 1009.58, 'PAGADO', 'Consultas y estudios de laboratorio'),
(74, 351, 9, 4, '2026-09-16', '2026-09-22', 163700.00, 144398.13, 'PAGADO', 'Intervención quirúrgica programada'),
(75, 169, 1, 1, '2026-09-25', '2026-10-12', 24850.00, NULL, 'EN_REVISION', 'Choque con otro vehículo'),
(76, 5, 9, 4, '2026-10-04', '2026-10-04', 391750.00, NULL, 'EN_REVISION', 'Intervención quirúrgica programada'),
(77, 349, 1, 1, '2026-11-02', '2026-11-03', 52250.00, 43441.70, 'APROBADO', 'Choque con otro vehículo');

-- Pagos de siniestros (62 registros)
INSERT INTO pagos_siniestros (pago_siniestro_id, siniestro_id, fecha_pago, monto, beneficiario) VALUES
(1, 3, '2023-08-12', 1741.28, 'Eduardo Chávez'),
(2, 4, '2023-10-25', 4646.62, 'Sofía Medina'),
(3, 5, '2023-11-13', 14249.78, 'Daniela Herrera'),
(4, 6, '2023-12-01', 100256.45, 'Daniela Herrera'),
(5, 6, '2023-12-13', 66837.63, 'Daniela Herrera'),
(6, 7, '2023-12-17', 20677.35, 'Eduardo Cruz'),
(7, 8, '2024-01-05', 33295.37, 'Iván Ramírez'),
(8, 9, '2024-02-07', 13580.97, 'Ana López'),
(9, 11, '2024-03-01', 5272.96, 'Sofía Medina'),
(10, 12, '2024-03-22', 18814.62, 'Fernando Mendoza'),
(11, 13, '2024-05-06', 43155.13, 'Eduardo Chávez'),
(12, 14, '2024-06-18', 3539.71, 'Mariana Vázquez'),
(13, 15, '2024-06-10', 1956.90, 'Eduardo Díaz'),
(14, 16, '2024-06-12', 38515.25, 'Eduardo Chávez'),
(15, 16, '2024-06-28', 25676.84, 'Eduardo Chávez'),
(16, 17, '2024-05-31', 17491.76, 'José Ortega'),
(17, 18, '2024-07-07', 4681.49, 'José Ortega'),
(18, 19, '2024-09-09', 71174.79, 'Fernando Mendoza'),
(19, 20, '2024-09-09', 4449.10, 'Héctor Mendoza'),
(20, 23, '2024-11-02', 9747.22, 'Pablo Hernández'),
(21, 24, '2024-11-04', 63679.17, 'Miguel Mendoza'),
(22, 25, '2024-11-11', 59450.57, 'Mariana González'),
(23, 25, '2024-12-01', 39633.72, 'Mariana González'),
(24, 26, '2024-11-13', 242325.00, 'Beneficiario designado'),
(25, 27, '2024-12-12', 15416.08, 'María López'),
(26, 30, '2025-02-07', 1952.78, 'Daniela Herrera'),
(27, 31, '2025-02-23', 1968.10, 'Alejandra Reyes'),
(28, 32, '2025-02-28', 178781.53, 'Gabriela Hernández'),
(29, 32, '2025-03-13', 119187.68, 'Gabriela Hernández'),
(30, 34, '2025-03-27', 7285.74, 'Alejandra Sánchez'),
(31, 35, '2025-03-17', 21961.65, 'Héctor Aguilar'),
(32, 36, '2025-05-23', 8031.54, 'Gabriela Hernández'),
(33, 38, '2025-06-24', 9722.00, 'Jorge Flores'),
(34, 39, '2025-07-05', 36480.91, 'Lucía Herrera'),
(35, 40, '2025-06-30', 7281.87, 'Eduardo González'),
(36, 41, '2025-07-17', 22321.29, 'Jorge Flores'),
(37, 42, '2025-08-19', 27599.02, 'Eduardo Mendoza'),
(38, 44, '2025-08-30', 7153.73, 'Luis Herrera'),
(39, 46, '2025-10-10', 43375.40, 'Eduardo González'),
(40, 47, '2025-12-11', 41654.78, 'Diana Jiménez'),
(41, 48, '2025-11-25', 43605.00, 'Ricardo Silva'),
(42, 50, '2026-01-25', 18361.79, 'Claudia Medina'),
(43, 51, '2026-01-28', 5817.14, 'Jorge Aguilar'),
(44, 52, '2026-02-18', 119502.94, 'Lucía Ramírez'),
(45, 52, '2026-03-04', 79668.63, 'Lucía Ramírez'),
(46, 53, '2026-02-17', 1090.91, 'Eduardo Díaz'),
(47, 55, '2026-04-20', 311886.75, 'Lucía Gómez'),
(48, 56, '2026-05-03', 36646.45, 'Diana Hernández'),
(49, 57, '2026-05-26', 12810.67, 'Eduardo Díaz'),
(50, 61, '2026-07-11', 20440.61, 'Ricardo Castillo'),
(51, 63, '2026-07-07', 100377.00, 'Claudia Medina'),
(52, 63, '2026-07-26', 66918.00, 'Claudia Medina'),
(53, 64, '2026-07-19', 22044.18, 'Fernando Mendoza'),
(54, 65, '2026-07-27', 1861.81, 'Eduardo González'),
(55, 66, '2026-07-31', 131577.53, 'Mariana Díaz'),
(56, 68, '2026-07-31', 11504.50, 'Diana Jiménez'),
(57, 69, '2026-08-14', 2039.39, 'Karla Rodríguez'),
(58, 70, '2026-09-09', 65743.15, 'Lucía Ramírez'),
(59, 72, '2026-09-23', 1358.60, 'Lucía Gómez'),
(60, 73, '2026-10-25', 1009.58, 'Pablo Hernández'),
(61, 74, '2026-10-08', 86638.88, 'Pablo Herrera'),
(62, 74, '2026-10-22', 57759.25, 'Pablo Herrera');

-- Tabla de mortalidad simulada (Gompertz-Makeham: qx = 0.0002 + 0.000045*e^(0.09x); mujeres = 75% de hombres) (166 registros)
INSERT INTO tabla_mortalidad (edad, sexo, qx) VALUES
(18, 'M', 0.00042739),
(18, 'F', 0.00032054),
(19, 'M', 0.00044880),
(19, 'F', 0.00033660),
(20, 'M', 0.00047223),
(20, 'F', 0.00035418),
(21, 'M', 0.00049787),
(21, 'F', 0.00037340),
(22, 'M', 0.00052592),
(22, 'F', 0.00039444),
(23, 'M', 0.00055662),
(23, 'F', 0.00041746),
(24, 'M', 0.00059020),
(24, 'F', 0.00044265),
(25, 'M', 0.00062695),
(25, 'F', 0.00047021),
(26, 'M', 0.00066716),
(26, 'F', 0.00050037),
(27, 'M', 0.00071115),
(27, 'F', 0.00053336),
(28, 'M', 0.00075929),
(28, 'F', 0.00056947),
(29, 'M', 0.00081196),
(29, 'F', 0.00060897),
(30, 'M', 0.00086959),
(30, 'F', 0.00065219),
(31, 'M', 0.00093265),
(31, 'F', 0.00069948),
(32, 'M', 0.00100164),
(32, 'F', 0.00075123),
(33, 'M', 0.00107714),
(33, 'F', 0.00080785),
(34, 'M', 0.00115974),
(34, 'F', 0.00086981),
(35, 'M', 0.00125012),
(35, 'F', 0.00093759),
(36, 'M', 0.00134902),
(36, 'F', 0.00101176),
(37, 'M', 0.00145723),
(37, 'F', 0.00109292),
(38, 'M', 0.00157562),
(38, 'F', 0.00118172),
(39, 'M', 0.00170517),
(39, 'F', 0.00127888),
(40, 'M', 0.00184692),
(40, 'F', 0.00138519),
(41, 'M', 0.00200202),
(41, 'F', 0.00150151),
(42, 'M', 0.00217172),
(42, 'F', 0.00162879),
(43, 'M', 0.00235741),
(43, 'F', 0.00176806),
(44, 'M', 0.00256058),
(44, 'F', 0.00192043),
(45, 'M', 0.00278289),
(45, 'F', 0.00208716),
(46, 'M', 0.00302613),
(46, 'F', 0.00226960),
(47, 'M', 0.00329228),
(47, 'F', 0.00246921),
(48, 'M', 0.00358349),
(48, 'F', 0.00268762),
(49, 'M', 0.00390213),
(49, 'F', 0.00292659),
(50, 'M', 0.00425077),
(50, 'F', 0.00318808),
(51, 'M', 0.00463225),
(51, 'F', 0.00347419),
(52, 'M', 0.00504965),
(52, 'F', 0.00378724),
(53, 'M', 0.00550637),
(53, 'F', 0.00412977),
(54, 'M', 0.00600609),
(54, 'F', 0.00450457),
(55, 'M', 0.00655287),
(55, 'F', 0.00491466),
(56, 'M', 0.00715115),
(56, 'F', 0.00536336),
(57, 'M', 0.00780577),
(57, 'F', 0.00585433),
(58, 'M', 0.00852204),
(58, 'F', 0.00639153),
(59, 'M', 0.00930576),
(59, 'F', 0.00697932),
(60, 'M', 0.01016329),
(60, 'F', 0.00762247),
(61, 'M', 0.01110157),
(61, 'F', 0.00832618),
(62, 'M', 0.01212822),
(62, 'F', 0.00909617),
(63, 'M', 0.01325155),
(63, 'F', 0.00993867),
(64, 'M', 0.01448067),
(64, 'F', 0.01086051),
(65, 'M', 0.01582555),
(65, 'F', 0.01186916),
(66, 'M', 0.01729707),
(66, 'F', 0.01297280),
(67, 'M', 0.01890718),
(67, 'F', 0.01418038),
(68, 'M', 0.02066891),
(68, 'F', 0.01550168),
(69, 'M', 0.02259656),
(69, 'F', 0.01694742),
(70, 'M', 0.02470574),
(70, 'F', 0.01852930),
(71, 'M', 0.02701355),
(71, 'F', 0.02026016),
(72, 'M', 0.02953869),
(72, 'F', 0.02215402),
(73, 'M', 0.03230164),
(73, 'F', 0.02422623),
(74, 'M', 0.03532479),
(74, 'F', 0.02649359),
(75, 'M', 0.03863264),
(75, 'F', 0.02897448),
(76, 'M', 0.04225201),
(76, 'F', 0.03168901),
(77, 'M', 0.04621223),
(77, 'F', 0.03465917),
(78, 'M', 0.05054540),
(78, 'F', 0.03790905),
(79, 'M', 0.05528664),
(79, 'F', 0.04146498),
(80, 'M', 0.06047438),
(80, 'F', 0.04535579),
(81, 'M', 0.06615068),
(81, 'F', 0.04961301),
(82, 'M', 0.07236154),
(82, 'F', 0.05427115),
(83, 'M', 0.07915730),
(83, 'F', 0.05936798),
(84, 'M', 0.08659305),
(84, 'F', 0.06494479),
(85, 'M', 0.09472905),
(85, 'F', 0.07104679),
(86, 'M', 0.10363126),
(86, 'F', 0.07772344),
(87, 'M', 0.11337182),
(87, 'F', 0.08502887),
(88, 'M', 0.12402970),
(88, 'F', 0.09302227),
(89, 'M', 0.13569127),
(89, 'F', 0.10176845),
(90, 'M', 0.14845106),
(90, 'F', 0.11133830),
(91, 'M', 0.16241250),
(91, 'F', 0.12180938),
(92, 'M', 0.17768875),
(92, 'F', 0.13326656),
(93, 'M', 0.19440362),
(93, 'F', 0.14580272),
(94, 'M', 0.21269261),
(94, 'F', 0.15951946),
(95, 'M', 0.23270395),
(95, 'F', 0.17452796),
(96, 'M', 0.25459984),
(96, 'F', 0.19094988),
(97, 'M', 0.27855777),
(97, 'F', 0.20891832),
(98, 'M', 0.30477191),
(98, 'F', 0.22857893),
(99, 'M', 0.33345475),
(99, 'F', 0.25009106),
(100, 'M', 0.36483878),
(100, 'F', 0.27362908);

-- ===== 02_indices_y_vistas.sql =====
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

-- ===== 03_rutinas_y_triggers.sql =====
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

-- ===== 04_consultas_analisis.sql =====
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

-- ===== 05_pruebas_transacciones.sql =====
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

-- ===== 06_verificacion_integridad.sql =====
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
