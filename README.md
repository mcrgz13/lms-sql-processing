# lms-sql-processing

Procesamiento en Synapse (dedicated SQL pool) de los datos de los LMS (Brightspace, Canvas y, más adelante, Moodle) que alimentan el cubo y los reportes LMS. Reemplaza las queries guardadas en la base de control (`apControl` / `apGlobal`) por procesos almacenados versionados en este repo.

## Estructura

```
lms-sql-processing/
├── brightspace/
│   ├── ddl/        tablas propias de Brightspace (Temp de paso, Hist, configuración de jerarquía)
│   ├── procesos/   procesos almacenados de Brightspace (Hist y Dim)
│   └── cuentas/    configuración por cuenta (reglas, jerarquía, zona horaria): <Cuenta>_<Nombre>.sql
├── canvas/         (pendiente: piloto USMP)
├── common/
│   ├── ddl/        tablas compartidas por todas las plataformas
│   └── procesos/   procesos que no dependen de la plataforma (resolución universidad / materia / ciclo)
└── docs/
    ├── arquitectura.md   decisiones de diseño: patrón Temp → Hist → Dim → Shiny, diferencial vs full, Staged vs Curated
    ├── plan.md           plan de la reingeniería
    ├── reglas/           documentación de las reglas de cada cuenta
    └── piloto-utb/       scripts que se corrieron en el piloto UTB (historial, no se vuelven a correr)
```

## Convenciones

- **Esquemas existentes**, sin crear esquemas nuevos: `Temp` (paso), `Hist` (historia de la fuente), `Dim`, `Fact`, `Shiny` (configuración y tablas oficiales), `Wip` (bitácoras y trabajo).
- **Un archivo por objeto**, con el nombre del objeto: `Esquema.Nombre.sql`.
- **Procesos `Esquema.CargaXxx @CuentaIntegracionLMSId`**: SQL fijo, se pueden volver a correr sin duplicar, devuelven un resumen de lo que hicieron y fallan con `THROW` cuando falta un insumo.
- **El grano es la cuenta LMS.** La universidad se resuelve una sola vez, en `Shiny.CursoAcademicoLMS`, con las reglas de `Shiny.ReglaUniversidadLMS`.
- **Nada específico de una cuenta dentro del código.** Ni nombres de tipos, ni acrónimos, ni zona horaria: todo eso va en tablas de configuración.

## Orden de ejecución diario (por cuenta)

| # | Paso | Quién |
|---|---|---|
| 1 | Copiar la extracción del día a `Temp.*` (Brightspace: diferencial desde `AP_Staged_Zone`; APM: completo) | ADF |
| 2 | `Hist.CargaBrightspaceOrgUnit` | SP |
| 3 | `Hist.CargaBrightspaceOrgUnitDescendiente` | SP |
| 4 | `Dim.CargaCursoLMSBrightspace` | SP |
| 5 | `Shiny.CargaCursoAcademicoLMS` | SP |

## Despliegue inicial

1. `common/ddl/*.sql` y `brightspace/ddl/*.sql`. Los de `Dim.CursoLMS_V2` y `Hist.BrightspaceOrgUnit` ya existen y solo se crean si faltan.
2. `common/procesos/*.sql` y `brightspace/procesos/*.sql`, para crear los procesos.
3. `brightspace/cuentas/<cuenta>.sql`.
4. Backfill de la cuenta desde `AP_Curated_Zone` (ejemplo: `docs/piloto-utb/04_backfill_temp_utb_curated.sql`) y después los procesos en el orden de arriba.
