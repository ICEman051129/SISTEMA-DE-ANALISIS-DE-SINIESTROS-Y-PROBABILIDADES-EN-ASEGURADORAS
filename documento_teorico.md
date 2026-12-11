# Documento teórico y metodológico

## Sistema de análisis de siniestros y probabilidades en aseguradoras

**Autor:** Mikel Augusto Marín Rodríguez
**Curso:** Administración y manejo de bases de datos · Facultad de Actuaría y Ciencia de Datos, UMSNH
**Motor:** MySQL 8.0.16 o superior · **Fecha de corte de los datos:** 2026-11-23

> Este documento complementa el [informe final en PDF](informe_final_trabajo_seguros.pdf), que contiene el diagrama entidad-relación y los resultados de las 18 consultas.

---

## Índice

1. [El porqué: problemática y contexto](#1-el-porqué-problemática-y-contexto)
2. [El para qué: objetivos e impacto](#2-el-para-qué-objetivos-e-impacto)
3. [El cómo (I): marco teórico de bases de datos](#3-el-cómo-i-marco-teórico-de-bases-de-datos)
4. [El cómo (II): marco teórico actuarial](#4-el-cómo-ii-marco-teórico-actuarial)
5. [El cómo (III): metodología paso a paso](#5-el-cómo-iii-metodología-paso-a-paso)
6. [Validación y cifras de referencia](#6-validación-y-cifras-de-referencia)
7. [Limitaciones y trabajo futuro](#7-limitaciones-y-trabajo-futuro)
8. [Referencias](#8-referencias)

---

## 1. El porqué: problemática y contexto

### 1.1 El negocio del seguro es un negocio de datos

Una aseguradora cobra una prima **hoy** a cambio de pagar siniestros **inciertos en el futuro**. Su solvencia depende de que lo cobrado cubra lo pagado, las comisiones y los gastos. Como el costo final solo se conoce después de vender la póliza, la empresa necesita registrar con precisión cada póliza emitida, cada pago de prima y cada reclamación, y poder consultarlos para estimar la probabilidad y el monto de los siniestros.

### 1.2 Problemática

Cuando esta información vive en hojas de cálculo aisladas o en tablas mal diseñadas, aparecen problemas conocidos:

| Problema | Consecuencia en una aseguradora |
|---|---|
| **Redundancia** (el mismo dato en varios lugares) | Un cliente con dos domicilios distintos; un producto con dos precios |
| **Datos derivados almacenados** (edad, saldo, total pagado) | Cifras desactualizadas que ya no coinciden con los movimientos |
| **Falta de reglas de integridad** | Siniestros fuera de la vigencia de la póliza, pagos que exceden lo aprobado, pólizas con fechas imposibles |
| **Operaciones sin transacciones** | Un pago registrado pero el siniestro sin actualizar: la contabilidad queda inconsistente |
| **Consultas lentas** | Reportes de siniestralidad que tardan minutos al crecer la cartera |
| **Tarifas sin sustento probabilístico** | Primas de vida que no reflejan la edad ni el sexo del asegurado |

### 1.3 Pregunta guía

> ¿Cómo diseñar y administrar una base de datos relacional que garantice la integridad de la información de una aseguradora y que, además, permita calcular con SQL los indicadores técnicos fundamentales (frecuencia, severidad, siniestralidad y prima pura) y tarificar un seguro de vida con una probabilidad de fallecimiento?

---

## 2. El para qué: objetivos e impacto

### 2.1 Objetivo general

Diseñar, implementar y verificar en MySQL un sistema de información para una aseguradora de cuatro ramos (autos, vida, gastos médicos y hogar) que integre administración de datos (esquema, integridad, optimización y transacciones) con análisis actuarial de siniestros.

### 2.2 Objetivos específicos

1. Modelar el negocio en **tercera forma normal** con restricciones de integridad declarativas (`PRIMARY KEY`, `FOREIGN KEY`, `UNIQUE`, `NOT NULL`, `DEFAULT`, `CHECK`).
2. Generar una **cartera sintética reproducible** para poder ejecutar y auditar el sistema sin datos reales.
3. **Optimizar** las consultas con índices, vistas y particionamiento, y mostrar la evidencia con `EXPLAIN`.
4. Encapsular las reglas de negocio en **funciones, procedimientos almacenados y *triggers*** con control de errores transaccional.
5. Responder **18 preguntas de negocio** con consultas SQL (CTE, funciones de ventana y subconsultas correlacionadas).
6. **Verificar** automáticamente la integridad y la calidad de los datos.

### 2.3 Impacto esperado

- **Para el negocio:** un reporte confiable de qué ramos, productos y agentes generan resultado técnico positivo, y qué pólizas cuestan más de lo que pagan.
- **Para la integridad:** reglas que el motor hace cumplir aunque el usuario cometa un error (por ejemplo, un siniestro fuera de vigencia **no puede** insertarse).
- **Para el perfil profesional:** el proyecto demuestra, sobre un caso actuarial completo, dominio de modelado relacional, SQL analítico, programación en el servidor de base de datos y razonamiento probabilístico.

---

## 3. El cómo (I): marco teórico de bases de datos

### 3.1 Modelo relacional y normalización

El modelo relacional (Codd, 1970) representa los datos como relaciones (tablas) y los asocia mediante llaves. La **normalización** elimina anomalías de inserción, actualización y borrado:

- **1FN:** los atributos son atómicos (no hay listas dentro de una celda).
- **2FN:** todo atributo no llave depende de **toda** la llave primaria.
- **3FN:** no hay dependencias transitivas; un atributo no llave no depende de otro atributo no llave.

Aplicación en este proyecto: el nombre de una entidad federativa no se repite en cada cliente, sino que vive en `estados` y se enlaza con `estado_id`. Lo mismo ocurre con ramos, productos y tipos de siniestro.

**Datos derivados.** La edad depende de `fecha_nacimiento` y de la fecha de referencia; el saldo de una póliza depende de la prima y de los pagos. Almacenarlos crearía dependencias que se desactualizan, así que se **calculan** mediante la función `fn_edad` y las vistas `vw_cartera_polizas` y `vw_siniestros_detalle`.

### 3.2 Integridad de los datos

| Tipo | Mecanismo | Ejemplo en el proyecto |
|---|---|---|
| De entidad | `PRIMARY KEY`, `UNIQUE` | `numero_poliza` único; `email` único por cliente |
| Referencial | `FOREIGN KEY ... ON DELETE RESTRICT` | No se puede borrar un cliente que tiene pólizas |
| De dominio | `CHECK`, `ENUM`, `NOT NULL`, `DEFAULT` | `monto > 0`; `fecha_fin > fecha_inicio`; `estatus` limitado a valores válidos |
| De negocio (entre tablas) | *Triggers* y procedimientos | El siniestro debe ocurrir dentro de la vigencia de su póliza |

Un `CHECK` solo ve la fila que se inserta; no puede consultar otra tabla. Por eso la regla "el siniestro ocurre dentro de la vigencia" se implementa con el *trigger* `trg_siniestros_bi`. Además, en MySQL ninguna restricción `CHECK` puede usar columnas que participen en una llave foránea con acciones referenciales, restricción que se respetó en el diseño.

### 3.3 Transacciones y propiedades ACID

Una **transacción** agrupa operaciones que deben ejecutarse completas o no ejecutarse (Gray y Reuter, 1993). Sus propiedades:

- **Atomicidad:** todo o nada. Pagar un siniestro implica insertar el pago **y** cambiar el estatus; si falla una parte, se revierte todo (`ROLLBACK`).
- **Consistencia:** la transacción lleva la base de un estado válido a otro válido.
- **Aislamiento:** transacciones concurrentes no se interfieren. Los procedimientos usan `SELECT ... FOR UPDATE` para bloquear la fila del siniestro o de la póliza y evitar, por ejemplo, un doble pago simultáneo.
- **Durabilidad:** lo confirmado con `COMMIT` persiste.

InnoDB implementa ACID. Se usan además `SAVEPOINT` y `ROLLBACK TO SAVEPOINT` para deshacer solo una parte de una transacción (Prueba 11).

**Patrón de manejo de errores.** Cada procedimiento declara un `EXIT HANDLER FOR SQLEXCEPTION` que: (1) lee el mensaje con `GET DIAGNOSTICS`, (2) hace `ROLLBACK` y (3) devuelve `ERROR: <mensaje>`. El orden importa: si se hiciera el `ROLLBACK` antes, el diagnóstico podría perderse. Las reglas de negocio se señalan con `SIGNAL SQLSTATE '45000'`.

### 3.4 Optimización: índices, vistas y particionamiento

- **Índices B-tree.** Aceleran filtros, uniones y ordenamientos a costa de espacio y de escrituras más lentas. Se crearon índices sobre las columnas de filtro frecuentes: estatus y fecha de fin de pólizas, vigencia, producto, fecha de ocurrencia y estatus de siniestros. En las llaves compuestas, el orden de las columnas importa: `(poliza_id, fecha_ocurrencia)` sirve a búsquedas por póliza y por póliza con rango de fechas.
- **Vistas.** Encapsulan consultas complejas (uniones y agregaciones) y evitan repetir lógica, además de ofrecer una interfaz estable a los usuarios del reporte.
- **Particionamiento por rango.** La bitácora de auditoría crece sin parar; se divide por año con `PARTITION BY RANGE (YEAR(fecha_evento))`. Una consulta con filtro de fecha solo recorre las particiones relevantes (*partition pruning*), lo que se comprueba con `EXPLAIN` (columna `partitions`). Limitación de MySQL: **las tablas particionadas no admiten llaves foráneas**, por lo que la bitácora referencia `siniestro_id` sin FK y la consistencia la garantiza el *trigger* de auditoría.
- **`EXPLAIN`.** Muestra el plan de ejecución; se revisan las columnas `key` (índice usado) y `partitions` (poda).

### 3.5 Programación en el servidor

| Objeto | Uso en el proyecto |
|---|---|
| **Función** (`fn_edad`, `fn_qx`, `fn_prima_riesgo_vida`) | Cálculos reutilizables dentro de consultas |
| **Procedimiento** (6) | Procesos de negocio con transacción: emitir, registrar, resolver, pagar, cancelar y actualizar estatus por lotes |
| **Trigger** (4) | Reglas automáticas que no se pueden saltar: validar vigencia, tope de pagos y auditoría |

---

## 4. El cómo (II): marco teórico actuarial

### 4.1 Exposición, frecuencia y severidad

El **modelo individual de riesgo** separa el costo de un portafolio en *cuántos* siniestros ocurren y *de qué tamaño* son (Klugman, Panjer y Willmot, 2019).

- **Exposición** $E$: tiempo-riesgo observado, medido en **pólizas-año**. Una póliza vigente 6 meses aporta 0.5. En la Consulta 3 se calcula con los días de vigencia dentro del año, divididos entre 365:

$$E = \sum_{i} \frac{\text{días de vigencia de la póliza } i \text{ dentro del periodo}}{365}$$

- **Frecuencia** $\lambda$: siniestros por unidad de exposición.

$$\lambda = \frac{N}{E}$$

- **Severidad** $\bar{X}$: monto medio por siniestro. En la Consulta 4 se mide con el monto reclamado; en la Consulta 6 con el monto aprobado de los siniestros aprobados o pagados.

$$\bar{X} = \frac{1}{N}\sum_{j=1}^{N} X_j$$

### 4.2 Prima pura

Si el número de siniestros y su monto son independientes, la **prima pura** (costo esperado por unidad de exposición) es:

$$\text{Prima pura} = \lambda \times \bar{X}$$

A la prima pura se le añaden gastos, comisiones y margen de utilidad para obtener la prima comercial. La Consulta 6 compara la prima pura contra la prima promedio cobrada; el cociente indica cuántas veces la prima cobrada cubre el costo esperado de siniestros (un valor menor que 1 señala una tarifa insuficiente).

### 4.3 Siniestralidad y resultado técnico

$$\text{Siniestralidad} = \frac{\text{Siniestros pagados}}{\text{Prima emitida}} \times 100$$

$$\text{Resultado técnico} = \text{Prima} - \text{Comisiones} - \text{Siniestros pagados}$$

La siniestralidad es un indicador básico de rentabilidad por ramo: cuanto más se acerca a 100 %, menos margen queda para comisiones, gastos y utilidad. En la práctica profesional se calcula sobre **prima devengada** e incluye la **reserva de siniestros pendientes**; aquí se usa la versión simplificada (pagado sobre emitida), lo cual se señala como limitación.

### 4.4 Probabilidad empírica de siniestro

La Consulta 18 estima la probabilidad de que una póliza tenga al menos un siniestro como la proporción observada:

$$\hat{p} = \frac{\text{pólizas con al menos un siniestro}}{\text{pólizas totales}}$$

### 4.5 Seguro de vida temporal a un año

**Probabilidad de fallecimiento.** $q_x$ es la probabilidad de que una persona de edad $x$ muera antes de cumplir $x+1$. Para un seguro temporal a 1 año con suma asegurada $S$, el valor esperado del pago es $S \cdot q_x$, que es la **prima de riesgo** (o prima pura de mortalidad), sin descuento financiero (Bowers et al., 1997).

**Tabla de mortalidad simulada (Gompertz-Makeham).** La ley de Gompertz-Makeham modela la fuerza de mortalidad como una constante (muertes accidentales, independientes de la edad) más un término exponencial creciente con la edad (envejecimiento). En este proyecto se simula con fines académicos:

$$q_x^{(M)} = 0.0002 + 0.000045\, e^{0.09\,x}, \qquad q_x^{(F)} = 0.75 \cdot q_x^{(M)}$$

para edades de 18 a 100 años. Ejemplo de comprobación: a los 18 años, $q_{18}^{(M)} = 0.0002 + 0.000045\,e^{1.62} \approx 0.000427$, valor que coincide con el registrado en la tabla. **No es una tabla oficial** y no debe usarse para tarificación real.

**Prima de vida del sistema.** La función `fn_prima_riesgo_vida` aplica un recargo de seguridad $\theta$ a la prima de riesgo, y el procedimiento `sp_emitir_poliza` suma la prima base del producto:

$$P_{\text{vida}} = P_{\text{base}} + S \cdot q_x \cdot (1+\theta), \qquad \theta = 0.30$$

La edad $x$ se calcula con `TIMESTAMPDIFF(YEAR, fecha_nacimiento, fecha_inicio)`.

**Otros ramos.** Autos, gastos médicos y hogar usan una tarifa lineal sobre la suma asegurada:

$$P = P_{\text{base}} + S \cdot t$$

donde $t$ es la `tasa_prima` del producto. Ejemplo (Prueba 1 del proyecto): producto *Auto Amplia* con $P_{\text{base}}=4{,}500$, $t=0.018$ y $S=350{,}000$ da \$4{,}500 + 350{,}000 \times 0.018 = 10{,}800$.

### 4.6 Prima no devengada en una cancelación

Cuando se cancela una póliza antes de su vencimiento, la parte de la prima que cubre el tiempo restante es **prima no devengada** y se reintegra de forma proporcional al tiempo:

$$\text{Devolución} = P \times \frac{\text{días restantes}}{\text{días totales de vigencia}}$$

El procedimiento `sp_cancelar_poliza` aplica esta fórmula (con `DATEDIFF`) y rechaza cancelar si existen siniestros posteriores a la fecha de cancelación.

---

## 5. El cómo (III): metodología paso a paso

| Paso | Actividad | Entregable | Archivo |
|---|---|---|---|
| 1 | **Análisis del negocio.** Identificar entidades (cliente, póliza, siniestro, etc.), reglas y preguntas a responder | Lista de entidades y de las 18 preguntas | — |
| 2 | **Diseño lógico.** Llevar el modelo a 3FN, definir catálogos y llaves; decidir qué datos se derivan en lugar de almacenarse | Diagrama entidad-relación | `README.md` |
| 3 | **Diseño físico.** Elegir tipos de dato (`DECIMAL` para dinero, `ENUM` para dominios cerrados), restricciones y la partición de la bitácora | 13 tablas | `sql/01_esquema_y_datos.sql` |
| 4 | **Generación de datos.** Crear una cartera sintética con semilla fija y coherente con las reglas (siniestros dentro de vigencia, pagos que suman lo aprobado) | 12 conjuntos de datos | `sql/01_...sql`, `data/*.csv` |
| 5 | **Optimización.** Crear índices y vistas; verificar con `EXPLAIN` el uso de índices y la poda de particiones | 6 índices, 4 vistas | `sql/02_indices_y_vistas.sql` |
| 6 | **Lógica de negocio.** Programar funciones, procedimientos transaccionales y *triggers*; probar los caminos de error | 3 funciones, 6 procedimientos, 4 triggers | `sql/03_rutinas_y_triggers.sql` |
| 7 | **Análisis.** Escribir las 18 consultas, ejecutándolas **antes** de las pruebas que modifican datos | 18 consultas | `sql/04_consultas_analisis.sql` |
| 8 | **Pruebas de transacciones.** Ejercitar casos válidos e inválidos: `COMMIT`, `ROLLBACK`, `SAVEPOINT`, errores de validación | 11 pruebas | `sql/05_pruebas_transacciones.sql` |
| 9 | **Verificación.** Comprobar conteos, reglas de negocio (esperado 0 problemas) y la cobertura de la tabla $q_x$ | 9 verificaciones de integridad | `sql/06_verificacion_integridad.sql` |
| 10 | **Empaquetado reproducible.** Un cuaderno de Colab que instala MySQL y ejecuta todo, más scripts `.sql` y datos en CSV | Cuaderno + repositorio | `notebooks/`, `sql/`, `data/` |

### 5.1 Decisiones de diseño y su justificación

- **`DECIMAL` y no `FLOAT` para dinero:** evita errores de redondeo binario en sumas y comparaciones de pagos.
- **`ON DELETE RESTRICT`:** en un sistema financiero no se borra en cascada; se conserva el historial.
- **Pagos en tablas separadas (`pagos_prima`, `pagos_siniestros`):** permiten pagos parciales y el saldo se obtiene sumando, no almacenándolo.
- **Doble barrera para los pagos:** el procedimiento `sp_pagar_siniestro` valida el tope y el *trigger* `trg_pagos_siniestros_bi` lo vuelve a validar, de modo que un `INSERT` directo tampoco puede excederlo.
- **Asignación de ajustador por carga:** `sp_registrar_siniestro` asigna el ajustador activo del ramo con menos casos abiertos (balanceo de carga).
- **Orden de ejecución:** las consultas de análisis se ejecutan antes de las pruebas de la Parte 5 porque estas modifican datos; así las cifras del análisis corresponden a la cartera original.

### 5.2 Casos de prueba (Parte 5)

| Prueba | Qué comprueba | Resultado esperado |
|---|---|---|
| 1 | Emitir póliza de autos | Prima 10,800.00 |
| 2 | Emitir póliza de vida | Prima = 800 + 1,000,000 · $q_{40}^{(M)}$ · 1.30 |
| 3 | Suma excesiva, agente inactivo, cliente inexistente | Tres mensajes `ERROR`, sin inserciones |
| 4 | Registrar siniestro válido | `OK`, ajustador asignado |
| 5 | Fuera de vigencia, tipo de otro ramo, monto excesivo | Tres mensajes `ERROR` |
| 6 | Aprobar siniestro | Estatus `APROBADO` |
| 7 | Pago parcial, pago excedente y liquidación | Parcial `OK`; excedente `ERROR` con `ROLLBACK`; liquidación pasa a `PAGADO` |
| 8 | Bitácora de auditoría | Transiciones registradas por el *trigger* |
| 9 | Cancelar póliza y reintentar | Primera `OK` con prima no devengada; segunda `ERROR` |
| 10 | Proceso por lotes de vencimientos | Pólizas vigentes con fecha vencida pasan a `VENCIDA` |
| 11 | `SAVEPOINT` y `ROLLBACK` | El conteo de pagos vuelve al valor inicial |

---

## 6. Validación y cifras de referencia

### 6.1 Verificaciones internas

La Parte 6 ejecuta nueve verificaciones de reglas de negocio, cuyo resultado esperado es **0 registros con problema**:

1. Pólizas con vigencia inválida
2. Siniestros fuera de la vigencia de su póliza
3. Siniestros cuyo tipo pertenece a otro ramo
4. Siniestros con monto reclamado mayor a la suma asegurada
5. Siniestros `PAGADO` cuyos pagos no igualan lo aprobado
6. Siniestros con pagos mayores al monto aprobado
7. Siniestros sin ajustador que ya no están `REPORTADO`
8. Pólizas con pagos de prima mayores a la prima anual
9. Correos electrónicos duplicados

Además, la verificación 8.3 confirma que todas las edades de la cartera de vida están cubiertas por la tabla $q_x$ (de lo contrario `fn_qx` lanzaría un error al tarificar) y la 8.4 que las filas de la bitácora caen en la partición del año en curso.

### 6.2 Contraste independiente

Como comprobación cruzada, las cifras por ramo se recalcularon **fuera de MySQL**, leyendo los CSV con Python (pandas). Deben coincidir con las Consultas 1 y 5:

| Ramo | Pólizas | Prima emitida | Siniestros pagados | Siniestralidad |
|---|---:|---:|---:|---:|
| Autos | 187 | \$1,684,700.00 | \$1,085,146.54 | 64.41 % |
| Gastos médicos | 94 | \$1,102,200.00 | \$835,431.05 | 75.80 % |
| Hogar | 66 | \$499,400.00 | \$490,783.95 | 98.27 % |
| Vida | 53 | \$493,454.69 | \$242,325.00 | 49.11 % |
| **Total** | **400** | **\$3,779,754.69** | **\$2,653,686.54** | **70.21 %** |

Distribución de los 77 siniestros por estatus: 54 `PAGADO`, 13 `RECHAZADO`, 5 `APROBADO` y 5 `EN_REVISION`. La cartera de 400 pólizas tiene 136 `VIGENTE`, 243 `VENCIDA` y 21 `CANCELADA`.

### 6.3 Lectura de los resultados

- **Hogar** presenta la siniestralidad más alta (98.27 %): casi toda la prima se va en siniestros, lo que deja sin margen para comisiones y gastos. Indicaría una tarifa insuficiente, aunque con solo 10 siniestros la conclusión es frágil.
- **Autos** concentra la mayor frecuencia (45 de los 77 siniestros) con una severidad media reclamada baja (≈ \$36,688), mientras que **gastos médicos** tiene menos siniestros pero más costosos (≈ \$70,060 de media reclamada).
- **Vida** tiene un único siniestro (un fallecimiento por accidente con monto reclamado de \$500,000), por lo que su siniestralidad de 49.11 % depende de un solo evento y tiene **muy baja credibilidad estadística**. Es una advertencia metodológica importante: con tan pocos eventos, la frecuencia observada no es confiable y por eso la tarificación de vida se apoya en la tabla $q_x$ y no en la experiencia propia.

---

## 7. Limitaciones y trabajo futuro

**Limitaciones**

- Los datos son **sintéticos**; los indicadores demuestran la metodología, no el comportamiento de un mercado real.
- La tabla de mortalidad es **simulada** y de vigencia académica.
- La siniestralidad usa prima emitida y siniestros pagados, **sin** prima devengada ni reservas de siniestros pendientes (IBNR y de reporte).
- La prima pura supone independencia entre frecuencia y severidad y no incorpora distribuciones de probabilidad ajustadas (por ejemplo Poisson para el número y lognormal o gamma para el monto).
- No se modelan reaseguro, deducibles aplicados a cada pago ni coaseguro; `deducible_pct` está definido en el producto pero las consultas no lo usan.
- El sistema es de un solo usuario; no se evaluó el desempeño con grandes volúmenes ni la concurrencia real.

**Trabajo futuro**

- Ajustar distribuciones de frecuencia y severidad y calcular primas con principios de cálculo de prima (por ejemplo, desviación estándar).
- Incorporar reservas de siniestros pendientes y siniestralidad sobre prima devengada.
- Sustituir la tabla simulada por una tabla de mortalidad oficial.
- Añadir roles y permisos (`GRANT`), respaldos y pruebas de carga.
- Conectar el modelo a un tablero (Power BI o Python) para visualizar los indicadores.

---

## 8. Referencias

- Bowers, N. L., Gerber, H. U., Hickman, J. C., Jones, D. A. y Nesbitt, C. J. (1997). *Actuarial Mathematics* (2.ª ed.). Society of Actuaries.
- Codd, E. F. (1970). A relational model of data for large shared data banks. *Communications of the ACM, 13*(6), 377-387.
- Elmasri, R. y Navathe, S. B. (2016). *Fundamentals of Database Systems* (7.ª ed.). Pearson.
- Gray, J. y Reuter, A. (1993). *Transaction Processing: Concepts and Techniques*. Morgan Kaufmann.
- Klugman, S. A., Panjer, H. H. y Willmot, G. E. (2019). *Loss Models: From Data to Decisions* (5.ª ed.). Wiley.
- Oracle. *MySQL 8.0 Reference Manual*: restricciones `CHECK`, particionamiento, rutinas almacenadas y *triggers*. https://dev.mysql.com/doc/refman/8.0/en/
