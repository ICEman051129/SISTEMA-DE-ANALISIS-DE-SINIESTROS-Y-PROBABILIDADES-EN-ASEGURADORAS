# Sistema de análisis de siniestros y probabilidades en aseguradoras

Base de datos relacional en **MySQL 8** para administrar la operación de una aseguradora (clientes, pólizas, cobranza, siniestros y pagos) y analizar su **frecuencia, severidad, siniestralidad y prima pura** con SQL. Incluye tarificación del ramo de vida con una tabla de mortalidad (probabilidad *qx*), rutinas almacenadas con control de transacciones y una verificación automática de la integridad de los datos.

**Autor:** Mikel Augusto Marín Rodríguez
**Curso:** Administración y manejo de bases de datos · Facultad de Actuaría y Ciencia de Datos, Universidad Michoacana de San Nicolás de Hidalgo (UMSNH)
**Fecha de corte de los datos:** 2026-11-23

> 📄 **Informe final del curso (PDF, 34 páginas):** [`docs/informe_final_trabajo_seguros.pdf`](docs/informe_final_trabajo_seguros.pdf) — modelo entidad-relación, normalización, las 18 consultas con sus resultados, pruebas y conclusiones.
> 📄 **Documento teórico y metodológico** (el *porqué*, el *para qué* y el *cómo*): [`docs/documento_teorico.md`](docs/documento_teorico.md).

---

## 1. Resumen ejecutivo

Una aseguradora necesita responder preguntas como: ¿qué ramo es rentable?, ¿cuánto cuesta en promedio un siniestro?, ¿qué pólizas cuestan más de lo que pagan? y ¿cuánto debería cobrarse por un seguro de vida según la edad? Este proyecto construye el sistema que permite responderlas:

| Componente | Qué contiene |
|---|---|
| **Esquema** | 13 tablas en 3FN con llaves primarias y foráneas, `UNIQUE`, `NOT NULL`, `DEFAULT` y `CHECK`; una tabla particionada por año (bitácora) |
| **Datos** | Cartera **sintética** y reproducible: 120 clientes, 400 pólizas, 1,139 pagos de prima, 77 siniestros, 62 pagos de siniestros y una tabla de mortalidad simulada |
| **Optimización** | 6 índices adicionales, 4 vistas y evidencia con `EXPLAIN` (uso de índices y poda de particiones) |
| **Lógica de negocio** | 3 funciones, 6 procedimientos almacenados y 4 *triggers* |
| **Análisis** | 18 consultas (CTE, funciones de ventana, subconsultas correlacionadas) |
| **Calidad** | Pruebas de `COMMIT`, `ROLLBACK` y `SAVEPOINT` + 9 verificaciones de integridad que deben dar 0 problemas |

## 2. Estructura del repositorio

```
seguros-db-actuarial/
├── README.md                      ← este archivo
├── docs/
│   ├── informe_final_trabajo_seguros.pdf   ← informe del curso con resultados
│   └── documento_teorico.md       ← porqué, para qué y cómo (marco teórico y metodología)
├── notebooks/
│   └── trabajo_final_seguros_colab.ipynb   ← producto principal: ejecuta todo en Google Colab
├── sql/                           ← el mismo código, en archivos .sql independientes
│   ├── trabajo_final_seguros.sql  ← script único con las 6 partes (Workbench)
│   ├── 00_ejecutar_todo.sql       ← ejecuta las 6 partes en orden (cliente mysql)
│   ├── 01_esquema_y_datos.sql
│   ├── 02_indices_y_vistas.sql
│   ├── 03_rutinas_y_triggers.sql
│   ├── 04_consultas_analisis.sql
│   ├── 05_pruebas_transacciones.sql
│   └── 06_verificacion_integridad.sql
└── data/                          ← insumos de datos en CSV (una tabla por archivo)
```

## 3. Modelo de datos

```mermaid
erDiagram
    estados ||--o{ clientes : "reside en"
    ramos ||--o{ productos : "agrupa"
    ramos ||--o{ tipos_siniestro : "define"
    ramos ||--o{ ajustadores : "especializa"
    clientes ||--o{ polizas : "contrata"
    productos ||--o{ polizas : "es de"
    agentes ||--o{ polizas : "vende"
    polizas ||--o{ pagos_prima : "recibe"
    polizas ||--o{ siniestros : "reporta"
    tipos_siniestro ||--o{ siniestros : "clasifica"
    ajustadores |o--o{ siniestros : "atiende"
    siniestros ||--o{ pagos_siniestros : "genera"
    siniestros ||..o{ bitacora_siniestros : "se audita en (sin FK, tabla particionada)"
    tabla_mortalidad {
        int edad PK
        char sexo PK
        decimal qx
    }
```

Decisiones de diseño relevantes:

- **No se almacenan datos derivados** (edad, saldo, monto pagado): se calculan con `fn_edad`, vistas y agregaciones.
- **Catálogos separados** (estados, ramos, productos, tipos de siniestro) para evitar redundancia (3FN).
- La **bitácora** está particionada por año con `PARTITION BY RANGE (YEAR(fecha_evento))`. MySQL no permite llaves foráneas en tablas particionadas, por eso la integridad con `siniestros` la garantiza un *trigger*.

## 4. Requisitos

| Requisito | Detalle |
|---|---|
| Motor de base de datos | **MySQL 8.0.16 o superior** (necesita `CHECK` real, CTE y funciones de ventana) |
| Opción A (recomendada) | Cuenta de Google y navegador. No hay que instalar nada: el cuaderno instala MySQL dentro de Colab |
| Opción B (local) | MySQL Server 8.0.16+ y el cliente de línea de comandos `mysql` |
| Privilegios | Usuario con permiso para crear bases de datos, rutinas y *triggers* (en Colab se usa `root`) |
| Configuración | `log_bin_trust_function_creators = 1` (el cuaderno ya lo activa; en local, ver el paso B.2) |

## 5. Cómo ejecutarlo (paso a paso)

### Opción A · Google Colab (sin instalar nada)

1. Abre el cuaderno en Colab: `https://colab.research.google.com/github/TU_USUARIO/seguros-db-actuarial/blob/main/notebooks/trabajo_final_seguros_colab.ipynb`
   *(sustituye `TU_USUARIO` por tu usuario de GitHub; también puedes descargar el `.ipynb` y subirlo en colab.research.google.com).*
2. Menú **Entorno de ejecución → Ejecutar todo**. Tarda unos 3 a 5 minutos; casi todo es la instalación de MySQL.
3. Cada *Parte* imprime sus resultados debajo de su celda.
4. Si una parte falla, el cuaderno se detiene y muestra el mensaje de error.

> ⚠️ Las Partes 4 y 5 deben ejecutarse **en ese orden**: las pruebas de la Parte 5 modifican datos. Para repetir todo, vuelve a ejecutar desde la Parte 1 (recrea los objetos).

### Opción B · MySQL en tu computadora

> Con MySQL Workbench basta abrir `sql/trabajo_final_seguros.sql` y ejecutarlo completo; los pasos de abajo son para la línea de comandos.

1. Clona el repositorio y entra a la carpeta:
   ```bash
   git clone https://github.com/TU_USUARIO/seguros-db-actuarial.git
   cd seguros-db-actuarial
   ```
2. Permite crear funciones y *triggers* (una sola vez, requiere un usuario administrador):
   ```bash
   mysql -u root -p -e "SET GLOBAL log_bin_trust_function_creators = 1;"
   ```
3. Ejecuta el proyecto completo **desde la raíz del repositorio** (las rutas del script son relativas):
   ```bash
   mysql -u root -p --default-character-set=utf8mb4 --table < sql/00_ejecutar_todo.sql
   ```
4. O ejecuta cada parte por separado, en orden (cada archivo empieza con `USE seguros_db;`):
   ```bash
   mysql -u root -p --default-character-set=utf8mb4 --table < sql/01_esquema_y_datos.sql
   mysql -u root -p --default-character-set=utf8mb4 --table < sql/02_indices_y_vistas.sql
   # ... y así hasta 06_verificacion_integridad.sql
   ```

> Los archivos `.sql` usan `DELIMITER //` en la parte 3, una instrucción del **cliente** `mysql`. Ejecútalos con el cliente de línea de comandos o MySQL Workbench, no con conectores de programación (Python, JDBC, etc.).

## 6. Contenido de cada parte

| Parte | Archivo | Qué hace |
|---|---|---|
| 1 | `01_esquema_y_datos.sql` | Crea `seguros_db`, las 13 tablas con sus restricciones y carga los datos sintéticos |
| 2 | `02_indices_y_vistas.sql` | Índices, 4 vistas (`vw_cartera_polizas`, `vw_siniestros_detalle`, `vw_siniestros_pendientes`, `vw_siniestralidad_ramo`) y evidencia con `EXPLAIN` |
| 3 | `03_rutinas_y_triggers.sql` | Funciones actuariales, 6 procedimientos y 4 *triggers* |
| 4 | `04_consultas_analisis.sql` | Las 18 consultas de análisis |
| 5 | `05_pruebas_transacciones.sql` | 11 pruebas de transacciones y manejo de errores |
| 6 | `06_verificacion_integridad.sql` | Conteos, reglas de negocio (esperado: 0 problemas) y cobertura de la tabla *qx* |

**Funciones:** `fn_edad` (edad a una fecha), `fn_qx` (probabilidad de fallecimiento) y `fn_prima_riesgo_vida` (prima de riesgo de un temporal a 1 año).

**Procedimientos:** `sp_emitir_poliza`, `sp_registrar_siniestro`, `sp_resolver_siniestro`, `sp_pagar_siniestro`, `sp_cancelar_poliza` y `sp_actualizar_estatus_polizas`. Todos abren una transacción, validan reglas de negocio con `SIGNAL` y, ante un error, hacen `ROLLBACK` y devuelven `ERROR: ...`.

**Triggers:** vigencia del siniestro (`trg_siniestros_bi`), tope de pagos contra lo aprobado (`trg_pagos_siniestros_bi`) y auditoría de altas y cambios de estatus (`trg_siniestros_ai`, `trg_siniestros_au`).

### Las 18 consultas

| # | Pregunta de negocio |
|---|---|
| 1 | Cartera de pólizas por ramo |
| 2 | Clientes con mayor prima contratada |
| 3 | Frecuencia de siniestros por ramo y año (exposición en pólizas-año) |
| 4 | Severidad por tipo de siniestro |
| 5 | Siniestralidad por ramo (pagado / prima emitida) |
| 6 | Prima pura (frecuencia × severidad) frente a la prima cobrada |
| 7 | Siniestros abiertos por antigüedad |
| 8 | Ranking de agentes por prima colocada |
| 9 | Clientes con siniestros recurrentes |
| 10 | Pólizas cuyo costo de siniestros supera la prima |
| 11 | Tiempos de reporte y de primer pago por ramo |
| 12 | Vida: probabilidad *qx* y prima de riesgo esperada |
| 13 | Pólizas vencidas con saldo pendiente de cobranza |
| 14 | Evolución mensual con acumulado, variación y promedio móvil |
| 15 | Concentración de la suma asegurada por estado |
| 16 | Resultado técnico por producto (prima − comisiones − siniestros) |
| 17 | Top 3 de siniestros por ramo |
| 18 | Probabilidad empírica de siniestro por ramo |

## 7. Datos

Todos los datos son **ficticios y sintéticos** (generados con semilla fija) y no corresponden a personas reales. Están en dos formas equivalentes:

- **Dentro de `sql/01_esquema_y_datos.sql`** como sentencias `INSERT` (es la fuente que usa el cuaderno).
- **En `data/*.csv`**, una tabla por archivo, con encabezados y valores vacíos para `NULL`, para quien quiera revisarlos o cargarlos en otra herramienta.

| Archivo | Registros | Contenido |
|---|---:|---|
| `estados.csv` | 32 | Entidades federativas y región |
| `ramos.csv` | 4 | Autos, vida, gastos médicos y hogar |
| `productos.csv` | 9 | Productos, prima base, tasa y suma asegurada máxima |
| `tipos_siniestro.csv` | 13 | Tipos de siniestro por ramo y severidad |
| `agentes.csv` | 8 | Agentes y comisión |
| `ajustadores.csv` | 6 | Ajustadores por ramo |
| `clientes.csv` | 120 | Asegurados |
| `polizas.csv` | 400 | Contratos emitidos |
| `pagos_prima.csv` | 1,139 | Cobranza |
| `siniestros.csv` | 77 | Reclamaciones |
| `pagos_siniestros.csv` | 62 | Pagos (totales o parciales) de siniestros |
| `tabla_mortalidad.csv` | 166 | *qx* simulada, edades 18 a 100, por sexo |

La tabla de mortalidad sigue un modelo de Gompertz-Makeham simulado: `qx = 0.0002 + 0.000045·e^(0.09·x)` para hombres, y el 75 % de ese valor para mujeres. **No es una tabla oficial** (por ejemplo, no es la CNSF), y sus resultados no deben usarse para tarificar seguros reales.

## 8. Cifras de referencia

Para poder contrastar la ejecución, estas cifras se calcularon de forma independiente leyendo los CSV con Python (pandas). Coinciden con las Consultas 1 y 5 del informe final:

| Ramo | Pólizas | Prima emitida | Siniestros pagados | Siniestralidad |
|---|---:|---:|---:|---:|
| Autos | 187 | \$1,684,700.00 | \$1,085,146.54 | 64.41 % |
| Gastos médicos | 94 | \$1,102,200.00 | \$835,431.05 | 75.80 % |
| Hogar | 66 | \$499,400.00 | \$490,783.95 | 98.27 % |
| Vida | 53 | \$493,454.69 | \$242,325.00 | 49.11 % |

## 9. Limitaciones

- Los datos son sintéticos: los indicadores sirven para demostrar la metodología, no para sacar conclusiones sobre el mercado real.
- El ramo de **vida** tiene un solo siniestro en la cartera, por lo que su frecuencia y su siniestralidad tienen muy poca credibilidad estadística.
- La siniestralidad se calcula como *pagado / prima emitida* (no sobre prima devengada ni incluyendo reservas de siniestros pendientes), una simplificación que se discute en el documento teórico.
- La vista `vw_siniestros_pendientes` calcula la antigüedad contra `CURDATE()`; las consultas de análisis usan la fecha de corte fija `2026-11-23`.
- La Parte 5 **modifica datos**; para volver al estado inicial, ejecuta de nuevo desde la Parte 1.

## 10. Autoría

Proyecto de autoría propia para el curso de Administración y manejo de bases de datos (UMSNH). Los datos son ficticios.
