/* =====================================================================================
   Shiny.CargaCursoAcademicoLMS @CuentaIntegracionLMSId [, @FechaCorte]
   Resuelve universidad, materia y ciclo de cada curso de la cuenta con las reglas activas de
   Shiny.ReglaUniversidadLMS (orden menor gana) y:
     - deja 1 fila por curso en Wip.CursoAcademicoLMS_Resolucion (regla que cruzo o motivo de no cruzar)
     - publica en Shiny.CursoAcademicoLMS los cursos con Estado = 'OK' (inserta nuevos, actualiza cambios)
   Fuentes: Dim.CursoLMS_V2, Hist.BrightspaceOrgUnit (periodo y fecha UTC), Temp.APMCursoLMS,
            Dim.Materia, Dim.CicloDia, Fact.Materia (ActivoAPM), Shiny.CuentaUniversidadLMS.
   @FechaCorte: solo se publican cursos cuyo ciclo termina en o despues de esta fecha. Default: hoy - 1 anio.
   No borra de Shiny cursos que dejen de ser OK: los reporta en el resultado para revision.
   ProgramaId / ProfesorId no se tocan aqui (los llena la carga de inscripciones).
   Plataforma: hoy solo Brightspace (periodo y fecha UTC salen de Hist.BrightspaceOrgUnit).
               Canvas se agrega como otra rama de #Curso cuando se migre la primera cuenta Canvas.
   ===================================================================================== */
IF OBJECT_ID('Shiny.CargaCursoAcademicoLMS') IS NOT NULL DROP PROCEDURE Shiny.CargaCursoAcademicoLMS;
GO

CREATE PROCEDURE Shiny.CargaCursoAcademicoLMS
    @CuentaIntegracionLMSId INT,
    @FechaCorte             DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @FechaCorte IS NULL SET @FechaCorte = DATEADD(YEAR, -1, CAST(GETDATE() AS DATE));

    DECLARE @Plataforma VARCHAR(50);
    SET @Plataforma = (SELECT PlataformaLMS FROM Shiny.CuentaIntegracionLMS WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId);
    IF ISNULL(@Plataforma, '') <> 'Brightspace'
        THROW 50010, 'Plataforma no soportada todavia por Shiny.CargaCursoAcademicoLMS (solo Brightspace).', 1;

    IF NOT EXISTS (SELECT 1 FROM Shiny.ReglaUniversidadLMS WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId AND Activa = 1)
        THROW 50011, 'La cuenta no tiene reglas activas en Shiny.ReglaUniversidadLMS.', 1;

    -- APM se copia completo cada dia: si la regla esta activa y Temp viene vacia, fallo la copia (no "sin cambios").
    -- Seguir reasignaria cursos por MATERIA_CLAVE o los dejaria sin resolver.
    IF EXISTS (SELECT 1 FROM Shiny.ReglaUniversidadLMS WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId AND Activa = 1 AND Regla = 'COURSE_KEY_APM')
       AND NOT EXISTS (SELECT 1 FROM Temp.APMCursoLMS WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId)
        THROW 50013, 'Temp.APMCursoLMS esta vacia para la cuenta y la regla COURSE_KEY_APM esta activa.', 1;

    /* ---------- Insumos ---------- */
    IF OBJECT_ID('tempdb..#Univ') IS NOT NULL DROP TABLE #Univ;
    CREATE TABLE #Univ WITH (DISTRIBUTION = REPLICATE, HEAP) AS
    SELECT UniversidadId FROM Shiny.CuentaUniversidadLMS WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId;

    IF OBJECT_ID('tempdb..#Reglas') IS NOT NULL DROP TABLE #Reglas;
    CREATE TABLE #Reglas WITH (DISTRIBUTION = REPLICATE, HEAP) AS
    SELECT Ambito, Regla, Orden FROM Shiny.ReglaUniversidadLMS
    WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId AND Activa = 1;

    -- Ultima version de cada OrgUnit (para periodo y fecha de inicio UTC)
    IF OBJECT_ID('tempdb..#OrgUnitUlt') IS NOT NULL DROP TABLE #OrgUnitUlt;
    CREATE TABLE #OrgUnitUlt WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT OrgUnitId, Nombre, EsEliminado, FechaInicioUTC
    FROM (SELECT h.*, ROW_NUMBER() OVER (PARTITION BY h.OrgUnitId ORDER BY h.[Version] DESC) AS rn
          FROM Hist.BrightspaceOrgUnit h WHERE h.CuentaIntegracionLMSId = @CuentaIntegracionLMSId) x
    WHERE rn = 1;

    IF OBJECT_ID('tempdb..#Curso') IS NOT NULL DROP TABLE #Curso;
    CREATE TABLE #Curso WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT  v.CuentaIntegracionLMSId, v.CursoLMSId, v.CursoLMSIdOrigen, v.CursoLMSCodigo, v.CursoLMSNombre,
            h.EsEliminado, h.FechaInicioUTC,
            CASE WHEN p.Nombre LIKE '[0-9][0-9][0-9][0-9]-[0-9][0-9]' THEN p.Nombre END             AS PeriodoNombre,
            v.TipoCarrera,
            CAST(REPLACE(LEFT(v.CursoLMSCodigo, CHARINDEX('_', v.CursoLMSCodigo + '_') - 1), '-', '') AS VARCHAR(100)) AS ClaveNorm,
            CAST(CASE WHEN CHARINDEX('_', v.CursoLMSCodigo) > 0
                       AND SUBSTRING(v.CursoLMSCodigo, CHARINDEX('_', v.CursoLMSCodigo) + 1, 6) LIKE '[0-9][0-9][0-9][0-9][0-9][0-9]'
                      THEN SUBSTRING(v.CursoLMSCodigo, CHARINDEX('_', v.CursoLMSCodigo) + 1, 6) END AS CHAR(6)) AS CicloCodigo
    FROM Dim.CursoLMS_V2 v
    JOIN #OrgUnitUlt h      ON h.OrgUnitId = v.CursoLMSIdOrigen
    LEFT JOIN #OrgUnitUlt p ON p.OrgUnitId = v.PeriodoLMSIdOrigen
    WHERE v.CuentaIntegracionLMSId = @CuentaIntegracionLMSId;

    -- APM: grupo_lms -> universidad + materia. Un grupo con 2+ universidades o materias no se usa (ambiguo).
    IF OBJECT_ID('tempdb..#APM') IS NOT NULL DROP TABLE #APM;
    CREATE TABLE #APM WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT CourseKey, MIN(UniversidadId) AS UniversidadId, MIN(MateriaId) AS MateriaId
    FROM Temp.APMCursoLMS
    WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId AND CourseKey IS NOT NULL AND MateriaId IS NOT NULL
    GROUP BY CourseKey
    HAVING COUNT(DISTINCT UniversidadId) = 1 AND COUNT(DISTINCT MateriaId) = 1;

    -- Dim.Materia por clave sin guiones: 1 candidata por clave+universidad (activa primero, luego MateriaId menor)
    IF OBJECT_ID('tempdb..#MateriaClave') IS NOT NULL DROP TABLE #MateriaClave;
    CREATE TABLE #MateriaClave WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT ClaveNorm, UniversidadId, MateriaId
    FROM (SELECT CAST(REPLACE(m.MateriaClave, '-', '') AS VARCHAR(100)) AS ClaveNorm, m.MateriaInstitucionId AS UniversidadId,
                 CAST(m.MateriaId AS BIGINT) AS MateriaId,
                 ROW_NUMBER() OVER (PARTITION BY REPLACE(m.MateriaClave, '-', ''), m.MateriaInstitucionId
                                    ORDER BY CASE WHEN m.MateriaActiva = 1 THEN 0 ELSE 1 END, m.MateriaId) AS rn
          FROM Dim.Materia m
          JOIN #Univ u ON u.UniversidadId = m.MateriaInstitucionId
          WHERE m.MateriaClave IS NOT NULL) x
    WHERE rn = 1;

    IF OBJECT_ID('tempdb..#Ciclos') IS NOT NULL DROP TABLE #Ciclos;
    CREATE TABLE #Ciclos WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT c.UniversidadId, c.CicloId, TRY_CAST(c.CicloAnio AS INT) AS CicloAnio, TRY_CAST(c.CicloNumero AS INT) AS CicloNumero,
           CAST(MIN(c.fechainicioclases) AS DATE) AS InicioClases, CAST(MAX(c.fechafinclases) AS DATE) AS FinClases
    FROM Dim.CicloDia c
    JOIN #Univ u ON u.UniversidadId = c.UniversidadId
    GROUP BY c.UniversidadId, c.CicloId, TRY_CAST(c.CicloAnio AS INT), TRY_CAST(c.CicloNumero AS INT);

    /* ---------- Universidad (candidatas por regla activa, gana el menor Orden) ---------- */
    IF OBJECT_ID('tempdb..#CandUniv') IS NOT NULL DROP TABLE #CandUniv;
    CREATE TABLE #CandUniv WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT c.CursoLMSId, a.UniversidadId, r.Regla, r.Orden
    FROM #Curso c
    JOIN #APM a    ON a.CourseKey = CAST(c.CursoLMSIdOrigen AS VARCHAR(50))
    JOIN #Reglas r ON r.Ambito = 'UNIVERSIDAD' AND r.Regla = 'COURSE_KEY_APM'
    UNION ALL
    SELECT c.CursoLMSId, mc.UniversidadId, r.Regla, r.Orden
    FROM #Curso c
    JOIN (SELECT ClaveNorm, MIN(UniversidadId) AS UniversidadId
          FROM #MateriaClave GROUP BY ClaveNorm HAVING COUNT(*) = 1) mc   -- clave en 2+ universidades: no se adivina
      ON mc.ClaveNorm = c.ClaveNorm
    JOIN #Reglas r ON r.Ambito = 'UNIVERSIDAD' AND r.Regla = 'MATERIA_CLAVE';

    IF OBJECT_ID('tempdb..#ResUniv') IS NOT NULL DROP TABLE #ResUniv;
    CREATE TABLE #ResUniv WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT CursoLMSId, UniversidadId, Regla
    FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY CursoLMSId ORDER BY Orden) AS rn FROM #CandUniv) x
    WHERE rn = 1;

    /* ---------- Materia (dentro de la universidad resuelta) ---------- */
    IF OBJECT_ID('tempdb..#CandMat') IS NOT NULL DROP TABLE #CandMat;
    CREATE TABLE #CandMat WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT c.CursoLMSId, a.MateriaId, r.Regla, r.Orden
    FROM #Curso c
    JOIN #ResUniv ru ON ru.CursoLMSId = c.CursoLMSId
    JOIN #APM a      ON a.CourseKey = CAST(c.CursoLMSIdOrigen AS VARCHAR(50)) AND a.UniversidadId = ru.UniversidadId
    JOIN #Reglas r   ON r.Ambito = 'MATERIA' AND r.Regla = 'COURSE_KEY_APM'
    UNION ALL
    SELECT c.CursoLMSId, mc.MateriaId, r.Regla, r.Orden
    FROM #Curso c
    JOIN #ResUniv ru     ON ru.CursoLMSId = c.CursoLMSId
    JOIN #MateriaClave mc ON mc.ClaveNorm = c.ClaveNorm AND mc.UniversidadId = ru.UniversidadId
    JOIN #Reglas r       ON r.Ambito = 'MATERIA' AND r.Regla = 'MATERIA_CLAVE';

    IF OBJECT_ID('tempdb..#ResMat') IS NOT NULL DROP TABLE #ResMat;
    CREATE TABLE #ResMat WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT CursoLMSId, MateriaId, Regla
    FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY CursoLMSId ORDER BY Orden) AS rn FROM #CandMat) x
    WHERE rn = 1;

    /* ---------- Ciclo (AAAA + NN, luego se busca en Dim.CicloDia de la universidad resuelta) ---------- */
    IF OBJECT_ID('tempdb..#CandCiclo') IS NOT NULL DROP TABLE #CandCiclo;
    CREATE TABLE #CandCiclo WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT c.CursoLMSId, CAST(LEFT(c.PeriodoNombre, 4) AS INT) AS CicloAnio, CAST(RIGHT(c.PeriodoNombre, 2) AS INT) AS CicloNumero, r.Regla, r.Orden
    FROM #Curso c
    JOIN #Reglas r ON r.Ambito = 'CICLO' AND r.Regla = 'SEMESTER'
    WHERE c.PeriodoNombre IS NOT NULL
    UNION ALL
    SELECT c.CursoLMSId, CAST(LEFT(c.CicloCodigo, 4) AS INT), CAST(RIGHT(c.CicloCodigo, 2) AS INT), r.Regla, r.Orden
    FROM #Curso c
    JOIN #Reglas r ON r.Ambito = 'CICLO' AND r.Regla = 'CODIGO_CURSO'
    WHERE c.CicloCodigo IS NOT NULL
    UNION ALL
    SELECT c.CursoLMSId, ci.CicloAnio, ci.CicloNumero, r.Regla, r.Orden
    FROM #Curso c
    JOIN #ResUniv ru ON ru.CursoLMSId = c.CursoLMSId
    JOIN #Ciclos ci  ON ci.UniversidadId = ru.UniversidadId
                    AND CAST(c.FechaInicioUTC AS DATE) >= ci.InicioClases
                    AND CAST(c.FechaInicioUTC AS DATE) <  ci.FinClases
    JOIN #Reglas r   ON r.Ambito = 'CICLO' AND r.Regla = 'FECHA_INICIO';

    IF OBJECT_ID('tempdb..#ResCiclo') IS NOT NULL DROP TABLE #ResCiclo;
    CREATE TABLE #ResCiclo WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT CursoLMSId, CicloAnio, CicloNumero, Regla
    FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY CursoLMSId ORDER BY Orden, CicloAnio, CicloNumero) AS rn FROM #CandCiclo) x
    WHERE rn = 1;

    -- AAAA-NN -> CicloId de la universidad. Si hay 2+ CicloId (varios TipoPrograma) no se adivina.
    IF OBJECT_ID('tempdb..#CicloUnico') IS NOT NULL DROP TABLE #CicloUnico;
    CREATE TABLE #CicloUnico WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT UniversidadId, CicloAnio, CicloNumero, MIN(CicloId) AS CicloId, MAX(FinClases) AS FinClases, COUNT(DISTINCT CicloId) AS Ciclos
    FROM #Ciclos
    GROUP BY UniversidadId, CicloAnio, CicloNumero;

    /* ---------- Resolucion final ---------- */
    IF OBJECT_ID('tempdb..#Res') IS NOT NULL DROP TABLE #Res;
    CREATE TABLE #Res WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT  c.CuentaIntegracionLMSId, c.CursoLMSId, c.CursoLMSIdOrigen, c.CursoLMSCodigo, c.CursoLMSNombre,
            c.EsEliminado, c.FechaInicioUTC, c.PeriodoNombre, c.TipoCarrera, c.ClaveNorm, c.CicloCodigo,
            ru.UniversidadId, ru.Regla AS ReglaUniversidad,
            rm.MateriaId,     rm.Regla AS ReglaMateria,
            rc.CicloAnio, rc.CicloNumero, rc.Regla AS ReglaCiclo,
            CASE WHEN cu.Ciclos = 1 THEN cu.CicloId END AS CicloId,
            cu.FinClases,
            CASE
              WHEN ru.UniversidadId IS NULL THEN 'SIN_RESOLVER:SIN_UNIVERSIDAD'
              WHEN rm.MateriaId IS NULL     THEN 'SIN_RESOLVER:SIN_MATERIA'
              WHEN rc.CicloAnio IS NULL     THEN 'SIN_RESOLVER:SIN_CICLO'
              WHEN cu.CicloId IS NULL       THEN 'SIN_RESOLVER:CICLO_NO_EXISTE'
              WHEN cu.Ciclos > 1            THEN 'SIN_RESOLVER:CICLO_AMBIGUO'
              WHEN cu.FinClases < @FechaCorte THEN 'FUERA_DE_VENTANA'
              ELSE 'OK'
            END AS Estado
    FROM #Curso c
    LEFT JOIN #ResUniv ru  ON ru.CursoLMSId = c.CursoLMSId
    LEFT JOIN #ResMat rm   ON rm.CursoLMSId = c.CursoLMSId
    LEFT JOIN #ResCiclo rc ON rc.CursoLMSId = c.CursoLMSId
    LEFT JOIN #CicloUnico cu ON cu.UniversidadId = ru.UniversidadId AND cu.CicloAnio = rc.CicloAnio AND cu.CicloNumero = rc.CicloNumero;

    DECLARE @Filas BIGINT, @CursosDistintos BIGINT;
    SET @Filas = (SELECT COUNT_BIG(*) FROM #Res);
    SET @CursosDistintos = (SELECT COUNT_BIG(DISTINCT CursoLMSId) FROM #Res);
    IF @Filas <> @CursosDistintos
        THROW 50012, 'La resolucion genero mas de una fila por curso.', 1;

    /* ---------- Publicacion ---------- */
    IF OBJECT_ID('tempdb..#Publicar') IS NOT NULL DROP TABLE #Publicar;
    CREATE TABLE #Publicar WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT  r.CursoLMSId, r.UniversidadId, r.CicloId, r.MateriaId, r.ReglaUniversidad, r.ReglaMateria,
            CAST(CASE WHEN fm.MateriaId IS NOT NULL THEN 1 ELSE 0 END AS BIT) AS ActivoAPM
    FROM #Res r
    LEFT JOIN (SELECT DISTINCT f.UniversidadId, f.MateriaId, f.CicloId
               FROM Fact.Materia f JOIN #Univ u ON u.UniversidadId = f.UniversidadId) fm
           ON fm.UniversidadId = r.UniversidadId AND fm.MateriaId = r.MateriaId AND fm.CicloId = r.CicloId
    WHERE r.Estado = 'OK';

    DECLARE @Antes BIGINT, @Actualizados BIGINT;
    SET @Antes = (SELECT COUNT_BIG(*) FROM Shiny.CursoAcademicoLMS s JOIN #Curso c ON c.CursoLMSId = s.CursoLMSId);

    IF OBJECT_ID('tempdb..#Cambios') IS NOT NULL DROP TABLE #Cambios;
    CREATE TABLE #Cambios WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT p.*
    FROM #Publicar p
    JOIN Shiny.CursoAcademicoLMS s ON s.CursoLMSId = p.CursoLMSId AND s.UniversidadId = p.UniversidadId
    WHERE s.CicloId <> p.CicloId
       OR ISNULL(s.MateriaId, -1) <> ISNULL(p.MateriaId, -1)
       OR ISNULL(s.ActivoAPM, 0) <> p.ActivoAPM
       OR ISNULL(s.ReglaUniversidad, '') <> ISNULL(p.ReglaUniversidad, '')
       OR ISNULL(s.ReglaMateria, '') <> ISNULL(p.ReglaMateria, '');
    SET @Actualizados = (SELECT COUNT_BIG(*) FROM #Cambios);

    BEGIN TRY
        BEGIN TRANSACTION;

        DELETE FROM Wip.CursoAcademicoLMS_Resolucion WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId;

        INSERT INTO Wip.CursoAcademicoLMS_Resolucion
               (CuentaIntegracionLMSId, CursoLMSId, CursoLMSIdOrigen, CursoLMSCodigo, CursoLMSNombre, EsEliminado, FechaInicioUTC,
                PeriodoNombre, TipoCarrera, ClaveNorm, CicloCodigo, UniversidadId, ReglaUniversidad, MateriaId, ReglaMateria,
                CicloAnio, CicloNumero, ReglaCiclo, CicloId, FinClases, Estado, FechaCorte, CreatedOn)
        SELECT  CuentaIntegracionLMSId, CursoLMSId, CursoLMSIdOrigen, CursoLMSCodigo, CursoLMSNombre, EsEliminado, FechaInicioUTC,
                PeriodoNombre, TipoCarrera, ClaveNorm, CicloCodigo, UniversidadId, ReglaUniversidad, MateriaId, ReglaMateria,
                CicloAnio, CicloNumero, ReglaCiclo, CicloId, FinClases, Estado, @FechaCorte, SYSDATETIME()
        FROM #Res;

        UPDATE Shiny.CursoAcademicoLMS
        SET    CicloId          = c.CicloId,
               MateriaId        = c.MateriaId,
               ReglaUniversidad = c.ReglaUniversidad,
               ReglaMateria     = c.ReglaMateria,
               ActivoAPM        = c.ActivoAPM,
               ModifiedOn       = SYSDATETIME()
        FROM   #Cambios c
        WHERE  Shiny.CursoAcademicoLMS.CursoLMSId    = c.CursoLMSId
          AND  Shiny.CursoAcademicoLMS.UniversidadId = c.UniversidadId;

        INSERT INTO Shiny.CursoAcademicoLMS
               (CursoLMSId, UniversidadId, CicloId, MateriaId, ProgramaId, ProfesorId,
                ReglaUniversidad, ReglaMateria, ReglaPrograma, ReglaProfesor, CreatedOn, ModifiedOn, ActivoAPM)
        SELECT  p.CursoLMSId, p.UniversidadId, p.CicloId, p.MateriaId, NULL, NULL,
                p.ReglaUniversidad, p.ReglaMateria, NULL, NULL, SYSDATETIME(), SYSDATETIME(), p.ActivoAPM
        FROM #Publicar p
        WHERE NOT EXISTS (SELECT 1 FROM Shiny.CursoAcademicoLMS s
                          WHERE s.CursoLMSId = p.CursoLMSId AND s.UniversidadId = p.UniversidadId);

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH

    /* ---------- Resultado ---------- */
    SELECT 'Shiny.CursoAcademicoLMS' AS Tabla, @CuentaIntegracionLMSId AS CuentaIntegracionLMSId, @FechaCorte AS FechaCorte,
           (SELECT COUNT_BIG(*) FROM #Res)                           AS Cursos,
           (SELECT COUNT_BIG(*) FROM #Res WHERE Estado = 'OK')       AS CursosOK,
           (SELECT COUNT_BIG(*) FROM Shiny.CursoAcademicoLMS s JOIN #Curso c ON c.CursoLMSId = s.CursoLMSId) - @Antes AS Nuevos,
           @Actualizados                                              AS Actualizados,
           (SELECT COUNT_BIG(*) FROM Shiny.CursoAcademicoLMS s JOIN #Curso c ON c.CursoLMSId = s.CursoLMSId
             WHERE NOT EXISTS (SELECT 1 FROM #Publicar p WHERE p.CursoLMSId = s.CursoLMSId AND p.UniversidadId = s.UniversidadId)
           )                                                          AS PublicadosQueYaNoSonOK;

    SELECT Estado, UniversidadId, ReglaUniversidad, ReglaMateria, ReglaCiclo, COUNT_BIG(*) AS Cursos
    FROM #Res
    GROUP BY Estado, UniversidadId, ReglaUniversidad, ReglaMateria, ReglaCiclo;
END
GO
