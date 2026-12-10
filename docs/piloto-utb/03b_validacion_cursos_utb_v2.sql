/* =====================================================================================
   03b_validacion_cursos_utb_v2.sql      (SOLO LECTURA - correr despues del 03)
   Piloto UTB, cuenta 21. Valida contra la data cruda (External Tables), no contra las tablas viejas.
   La comparacion con el modelo viejo (V5) es informativa: explica diferencias, no es la referencia.

   V1. Cobertura: Course Offerings en la fuente vs Dim.CursoLMS_V2 (faltantes / sobrantes)
   V2. Atributos: codigo, nombre, activo, fechas UTC de la fuente vs V2/Hist
   V3. Resumen de resolucion por Estado y Regla
   V4. Cursos SIN_RESOLVER con alumnos en la fuente (los que importan) y motivo
   V5. Diferencias contra Dim.CursoLMS viejo (universidad / materia / ciclo) por OrgUnitId
   V6. Coherencia: Nivel de Formacion del LMS vs universidad resuelta
   V7. Wip vs Shiny: todo lo OK publicado, nada de mas
   V8. Lado APM: grupo_lms del APM que no existen como curso en el LMS
   V9. Lista para revisar en la plataforma: muestra de cursos OK por regla
   ===================================================================================== */

/* V1. Cobertura -------------------------------------------------------------------- */
WITH fuente AS (
    SELECT CAST(OrgUnitId AS BIGINT) AS OrgUnitId
    FROM (SELECT OrgUnitId, [Type], ROW_NUMBER() OVER (PARTITION BY OrgUnitId ORDER BY CAST([Version] AS BIGINT) DESC) rn
          FROM ExternalTable.StagedZone_LMS_Brightspace_unidades_de_organizacion_UTB) x
    WHERE rn = 1 AND [Type] = 'Course Offering'
), v2 AS (
    SELECT CursoLMSIdOrigen AS OrgUnitId FROM Dim.CursoLMS_V2 WHERE CuentaIntegracionLMSId = 21
)
SELECT 'en fuente' medida, COUNT(*) n FROM fuente
UNION ALL SELECT 'en V2', COUNT(*) FROM v2
UNION ALL SELECT 'falta en V2',    COUNT(*) FROM fuente f WHERE NOT EXISTS (SELECT 1 FROM v2 WHERE v2.OrgUnitId = f.OrgUnitId)
UNION ALL SELECT 'sobra en V2',    COUNT(*) FROM v2 WHERE NOT EXISTS (SELECT 1 FROM fuente f WHERE f.OrgUnitId = v2.OrgUnitId);
-- Esperado: 578 / 578 / 0 / 0


/* V2. Atributos (esperado 0 filas) -------------------------------------------------- */
WITH fuente AS (
    SELECT CAST(OrgUnitId AS BIGINT) OrgUnitId, LTRIM(RTRIM(Code)) Code, LTRIM(RTRIM(Name)) Name,
           CASE WHEN IsActive = 'True' AND IsDeleted = 'False' THEN 1 ELSE 0 END Activo,
           CAST(TRY_CAST(StartDate AS DATETIME2) AS DATETIME2(3)) InicioUTC
    FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY OrgUnitId ORDER BY CAST([Version] AS BIGINT) DESC) rn
          FROM ExternalTable.StagedZone_LMS_Brightspace_unidades_de_organizacion_UTB) x
    WHERE rn = 1 AND [Type] = 'Course Offering'
), hist AS (
    SELECT OrgUnitId, FechaInicioUTC
    FROM (SELECT OrgUnitId, FechaInicioUTC, ROW_NUMBER() OVER (PARTITION BY OrgUnitId ORDER BY [Version] DESC) rn
          FROM Hist.BrightspaceOrgUnit WHERE CuentaIntegracionLMSId = 21) x
    WHERE rn = 1
)
SELECT f.OrgUnitId, f.Code, v.CursoLMSCodigo, f.Name, v.CursoLMSNombre, f.Activo, v.CursoLMSActivo, f.InicioUTC, h.FechaInicioUTC
FROM fuente f
JOIN Dim.CursoLMS_V2 v ON v.CuentaIntegracionLMSId = 21 AND v.CursoLMSIdOrigen = f.OrgUnitId
JOIN hist h ON h.OrgUnitId = f.OrgUnitId
WHERE ISNULL(f.Code, '') <> ISNULL(v.CursoLMSCodigo, '')
   OR ISNULL(f.Name, '') <> ISNULL(v.CursoLMSNombre, '')
   OR f.Activo <> v.CursoLMSActivo
   OR ISNULL(f.InicioUTC, '19000101') <> ISNULL(h.FechaInicioUTC, '19000101');


/* V3. Resumen de resolucion --------------------------------------------------------- */
-- Esperado con corte 2025-12-09: OK 175 (41=33, 42=142), FUERA_DE_VENTANA 210, SIN_RESOLVER:SIN_APM_NI_CLAVE 193
SELECT Estado, UniversidadId, ReglaUniversidad, ReglaMateria, ReglaCiclo,
       COUNT(*) cursos, SUM(CASE WHEN EsEliminado = 1 THEN 1 ELSE 0 END) eliminados
FROM Wip.CursoAcademicoLMS_UTB_Resolucion
GROUP BY Estado, UniversidadId, ReglaUniversidad, ReglaMateria, ReglaCiclo;


/* V4. SIN_RESOLVER con alumnos (revisar uno por uno; cada fila es candidata a regla nueva o a exclusion) */
WITH ins AS (
    SELECT CAST(OrgUnitId AS BIGINT) OrgUnitId,
           COUNT(DISTINCT CASE WHEN RoleName IN ('Estudiante', 'Learner') THEN UserId END) Estudiantes,
           COUNT(DISTINCT CASE WHEN RoleName = 'Profesor' THEN UserId END)                Profesores
    FROM ExternalTable.StagedZone_LMS_Brightspace_inscripciones_de_usuarios_UTB
    GROUP BY CAST(OrgUnitId AS BIGINT)
)
SELECT w.Estado, w.CursoLMSIdOrigen OrgUnitId, w.CursoLMSCodigo, w.CursoLMSNombre, w.ClaveNorm, w.CicloCodigo,
       w.PeriodoNombre, w.TipoCarrera, w.FechaInicioUTC, w.EsEliminado,
       ISNULL(i.Estudiantes, 0) Estudiantes, ISNULL(i.Profesores, 0) Profesores
FROM Wip.CursoAcademicoLMS_UTB_Resolucion w
LEFT JOIN ins i ON i.OrgUnitId = w.CursoLMSIdOrigen
WHERE w.Estado LIKE 'SIN_RESOLVER%'
  AND ISNULL(i.Estudiantes, 0) > 0
ORDER BY ISNULL(i.Estudiantes, 0) DESC;
-- Hallazgo previo (2026-12-09): 9 cursos, todos de induccion/prueba. El mayor es 24292 "Induccion de Estudiantes" (780 alumnos)
-- Decision 2026-12-09: se mantienen como SIN_RESOLVER, sin regla extra (lo que se publica es lo que existe en APM).
-- Esta consulta sirve para detectar si aparece un curso academico real (no induccion/prueba) que falte en APM.

-- V4b. SIN_RESOLVER con codigo de ciclo pero clave inexistente en Dim.Materia (posible materia faltante en APM)
SELECT w.CursoLMSIdOrigen OrgUnitId, w.CursoLMSCodigo, w.CursoLMSNombre, w.ClaveNorm, w.CicloCodigo
FROM Wip.CursoAcademicoLMS_UTB_Resolucion w
WHERE w.Estado LIKE 'SIN_RESOLVER%' AND w.CicloCodigo IS NOT NULL;


/* V5. Contra el modelo viejo (informativo) ----------------------------------------- */
-- Viejo: 1 fila por OrgUnit (se toma la de Status=1 mas reciente).
-- Ojo: Dim.CursoLMS.CicloID casi siempre viene NULL; el ciclo/materia vigentes del modelo viejo estan en Shiny.CursoAcademicoLMS.
WITH viejo AS (
    SELECT CursoLMSIdOrigen, UniversidadId, MateriaId, CicloID
    FROM (SELECT d.CursoLMSIdOrigen, d.UniversidadId, s.MateriaId, s.CicloId AS CicloID,
                 ROW_NUMBER() OVER (PARTITION BY d.CursoLMSIdOrigen ORDER BY d.ModifiedOn DESC) rn
          FROM Dim.CursoLMS d
          LEFT JOIN Shiny.CursoAcademicoLMS s ON s.CursoLMSId = d.CursoLMSId AND s.UniversidadId = d.UniversidadId
          WHERE d.UniversidadId IN (41, 42, 43) AND d.Status = 1) x
    WHERE rn = 1
)
SELECT CASE
         WHEN v.CursoLMSIdOrigen IS NULL                       THEN '1 solo en V2'
         WHEN w.UniversidadId IS NULL                          THEN '2 solo en viejo (V2 sin resolver)'
         WHEN v.UniversidadId <> w.UniversidadId               THEN '3 distinta universidad'
         WHEN ISNULL(v.MateriaId, -1) <> ISNULL(w.MateriaId, -1) THEN '4 distinta materia'
         WHEN ISNULL(v.CicloID, -1) <> ISNULL(w.CicloId, -1)   THEN '5 distinto ciclo'
         ELSE '0 igual' END AS comparacion,
       w.UniversidadId univ_v2, v.UniversidadId univ_viejo, COUNT(*) cursos
FROM Wip.CursoAcademicoLMS_UTB_Resolucion w
FULL JOIN viejo v ON v.CursoLMSIdOrigen = w.CursoLMSIdOrigen
WHERE w.UniversidadId IS NOT NULL OR v.CursoLMSIdOrigen IS NOT NULL
GROUP BY CASE
         WHEN v.CursoLMSIdOrigen IS NULL                       THEN '1 solo en V2'
         WHEN w.UniversidadId IS NULL                          THEN '2 solo en viejo (V2 sin resolver)'
         WHEN v.UniversidadId <> w.UniversidadId               THEN '3 distinta universidad'
         WHEN ISNULL(v.MateriaId, -1) <> ISNULL(w.MateriaId, -1) THEN '4 distinta materia'
         WHEN ISNULL(v.CicloID, -1) <> ISNULL(w.CicloId, -1)   THEN '5 distinto ciclo'
         ELSE '0 igual' END,
       w.UniversidadId, v.UniversidadId;

-- V5b. Detalle de diferencias (para revisar en plataforma)
-- Ojo: Dim.CursoLMS.CicloID casi siempre viene NULL; el ciclo/materia vigentes del modelo viejo estan en Shiny.CursoAcademicoLMS.
WITH viejo AS (
    SELECT CursoLMSIdOrigen, UniversidadId, MateriaId, CicloID
    FROM (SELECT d.CursoLMSIdOrigen, d.UniversidadId, s.MateriaId, s.CicloId AS CicloID,
                 ROW_NUMBER() OVER (PARTITION BY d.CursoLMSIdOrigen ORDER BY d.ModifiedOn DESC) rn
          FROM Dim.CursoLMS d
          LEFT JOIN Shiny.CursoAcademicoLMS s ON s.CursoLMSId = d.CursoLMSId AND s.UniversidadId = d.UniversidadId
          WHERE d.UniversidadId IN (41, 42, 43) AND d.Status = 1) x
    WHERE rn = 1
)
SELECT w.CursoLMSIdOrigen, w.CursoLMSCodigo, w.CursoLMSNombre, w.Estado,
       v.UniversidadId univ_viejo, w.UniversidadId univ_v2, w.ReglaUniversidad,
       v.MateriaId materia_vieja, w.MateriaId materia_v2, w.ReglaMateria,
       v.CicloID ciclo_viejo, w.CicloId ciclo_v2, w.ReglaCiclo
FROM Wip.CursoAcademicoLMS_UTB_Resolucion w
JOIN viejo v ON v.CursoLMSIdOrigen = w.CursoLMSIdOrigen
WHERE w.UniversidadId IS NOT NULL
  AND (   v.UniversidadId <> w.UniversidadId
       OR ISNULL(v.MateriaId, -1) <> ISNULL(w.MateriaId, -1)
       OR ISNULL(v.CicloID, -1) <> ISNULL(w.CicloId, -1));


/* V6. Nivel de Formacion vs universidad (esperado: Pregrado->41, Maestria/Especializacion->42, Diplomado->43) */
SELECT LTRIM(RTRIM(TipoCarrera)) TipoCarrera, UniversidadId, ReglaUniversidad, COUNT(*) cursos
FROM Wip.CursoAcademicoLMS_UTB_Resolucion
WHERE UniversidadId IS NOT NULL
GROUP BY LTRIM(RTRIM(TipoCarrera)), UniversidadId, ReglaUniversidad;


/* V7. Wip vs Shiny (esperado 0 / 0) -------------------------------------------------- */
SELECT 'OK sin publicar' medida, COUNT(*) n
FROM Wip.CursoAcademicoLMS_UTB_Resolucion w
WHERE w.Estado = 'OK'
  AND NOT EXISTS (SELECT 1 FROM Shiny.CursoAcademicoLMS s WHERE s.CursoLMSId = w.CursoLMSId AND s.UniversidadId = w.UniversidadId)
UNION ALL
SELECT 'publicado que no es OK', COUNT(*)
FROM Shiny.CursoAcademicoLMS s
JOIN Dim.CursoLMS_V2 v ON v.CursoLMSId = s.CursoLMSId AND v.CuentaIntegracionLMSId = 21
WHERE NOT EXISTS (SELECT 1 FROM Wip.CursoAcademicoLMS_UTB_Resolucion w
                  WHERE w.CursoLMSId = s.CursoLMSId AND w.UniversidadId = s.UniversidadId AND w.Estado = 'OK');


/* V8. APM: grupo_lms que no existen como curso en el LMS ---------------------------- */
WITH apm AS (
    SELECT DISTINCT CAST(grupo_lms AS VARCHAR(50)) k, 41 u FROM ExternalTable.StagedZone_CRM_APManager_programas_materias_leads_correos_UTPG WHERE grupo_lms IS NOT NULL
    UNION SELECT CAST(grupo_lms AS VARCHAR(50)), 42 FROM ExternalTable.StagedZone_CRM_APManager_programas_materias_leads_correos_UTME WHERE grupo_lms IS NOT NULL
    UNION SELECT CAST(grupo_lms AS VARCHAR(50)), 43 FROM ExternalTable.StagedZone_CRM_APManager_programas_materias_leads_correos_UTEC WHERE grupo_lms IS NOT NULL
)
SELECT a.u UniversidadId, COUNT(*) grupos_apm,
       SUM(CASE WHEN v.CursoLMSId IS NULL THEN 1 ELSE 0 END) sin_curso_lms
FROM apm a
LEFT JOIN Dim.CursoLMS_V2 v ON v.CuentaIntegracionLMSId = 21 AND CAST(v.CursoLMSIdOrigen AS VARCHAR(50)) = a.k
GROUP BY a.u;


/* V9. Muestra para revisar en Brightspace (5 por universidad y regla) --------------- */
SELECT *
FROM (SELECT w.UniversidadId, w.ReglaUniversidad, w.ReglaCiclo, w.CursoLMSIdOrigen OrgUnitId, w.CursoLMSCodigo, w.CursoLMSNombre,
             w.MateriaId, m.MateriaClave, m.MateriaName, w.CicloAnio, w.CicloNumero, w.CicloId,
             ROW_NUMBER() OVER (PARTITION BY w.UniversidadId, w.ReglaUniversidad, w.ReglaCiclo ORDER BY NEWID()) rn
      FROM Wip.CursoAcademicoLMS_UTB_Resolucion w
      LEFT JOIN Dim.Materia m ON m.MateriaId = w.MateriaId
      WHERE w.Estado = 'OK') x
WHERE rn <= 5;
