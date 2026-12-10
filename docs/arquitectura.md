# Arquitectura

## Flujo

```
ADF (por cuenta) ──copia──▶ Temp.*  ──▶  Hist.*  ──▶  Dim.*_V2  ──▶  Shiny.CursoAcademicoLMS  ──▶  vistas del cubo
                             (paso)      (fuente       (1 fila por     (universidad / materia /       (UNION viejo + V2
                                          acumulada)    objeto LMS)     ciclo + regla que cruzó)        según ModeloV2)
```

- **Sin base de control.** ADF sabe qué copiar por cuenta: ruta del lake y tablas APM de sus universidades. Synapse solo ejecuta procesos con `@CuentaIntegracionLMSId`.
- **Tablas de paso comunes en `Temp`**, con la columna `CuentaIntegracionLMSId`. ADF borra las filas de la cuenta y luego inserta las del día. Así los procesos son SQL fijo, sin nombres de External Table por cuenta ni SQL dinámico.
- **Configuración en tablas:**
  - `Shiny.CuentaIntegracionLMS` (plataforma, `TimeZoneId`)
  - `Shiny.CuentaUniversidadLMS` (universidades de la cuenta, `ModeloV2`)
  - `Shiny.ReglaUniversidadLMS` (reglas por ámbito y orden)
  - `Shiny.JerarquiaOrgUnitLMS` (solo Brightspace)

## Diferencial vs. completo

| Fuente | Qué llega cada día | Ruta del proceso diario | Backfill |
|---|---|---|---|
| Brightspace (BDS) | Diferencial | `AP_Staged_Zone` (se conservan ~7 días) | `AP_Curated_Zone` (acumulado desde el histórico) |
| Canvas (CDP) | Completo | `AP_Staged_Zone` | La misma foto completa |
| APM (`programas_materias_leads_correos_<Acrónimo>`) | Completo | `AP_Staged_Zone` | — |

Consecuencias:
- **En Brightspace, `Hist` es la única fuente completa**: no se puede reconstruir desde Staged. Si ADF falla más de ~7 días seguidos, hay que rellenar desde Curated.
- **Un diferencial vacío es normal en Brightspace.** En las fuentes completas, una copia vacía es un error. Por eso `Shiny.CargaCursoAcademicoLMS` falla si `Temp.APMCursoLMS` viene vacía y la regla `COURSE_KEY_APM` está activa.

## Transición en producción

Las tablas nuevas conviven con las viejas con sufijo `_V2`:
- Los IDs de `_V2` empiezan en 100,000,000 para no chocar en los `UNION`.
- Las vistas del cubo unen el modelo viejo (universidades con `ModeloV2 = 0`) con el V2 (`ModeloV2 = 1`).
- Cuando todas las universidades estén migradas, se renombra `_V2` al nombre original y las vistas vuelven a su forma inicial. Detalle en `plan.md` §3.1.

## Limitaciones conocidas

- **El árbol de Brightspace no trae bajas.** Si un curso se mueve de rama, la relación vieja permanece en `Hist.BrightspaceOrgUnitDescendiente`. Solo afecta los atributos descriptivos (carrera, facultad); universidad, materia y ciclo salen de APM, la clave y el código. Si llega a importar: reconstruir el árbol de la cuenta desde Curated.
- **El árbol no tiene profundidad.** Si hay varios ancestros del mismo tipo, se toma `MAX(nombre)`.
- **Cursos que dejan de cumplir las reglas no se borran de `Shiny.CursoAcademicoLMS`.** El proceso los reporta en `PublicadosQueYaNoSonOK` para revisarlos.
