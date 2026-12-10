/* =====================================================================================
   Dim.CargaCursoLMSBrightspace @CuentaIntegracionLMSId
   Fuente : Hist.BrightspaceOrgUnit (ultima version de cada OrgUnit) + Hist.BrightspaceOrgUnitDescendiente
            + Shiny.JerarquiaOrgUnitLMS (que tipo de unidad es periodo, carrera, facultad... en la cuenta)
   Destino: Dim.CursoLMS_V2 (1 fila por Course Offering de la cuenta, incluidos los borrados)
            En el cambio final (paso IV: _V2 -> nombre original) se ajusta el nombre de la tabla aqui.
   - Actualiza solo los cursos que cambiaron e inserta los nuevos (CursoLMSId = IDENTITY desde 100,000,000).
   - Hora local con Shiny.CuentaIntegracionLMS.TimeZoneId (zona del LMS de la cuenta).
   - Recalcula todos los cursos de la cuenta desde Hist cada dia (no depende de que el curso venga en el diferencial).
   - Jerarquia: sin CASE por nombre de tipo; los tipos de cada cuenta estan en Shiny.JerarquiaOrgUnitLMS.
     La tabla de descendientes no trae profundidad y un curso puede colgar de varias ramas; se toma MAX(nombre).
     Son atributos descriptivos, no deciden universidad/materia.
   ===================================================================================== */
IF OBJECT_ID('Dim.CargaCursoLMSBrightspace') IS NOT NULL DROP PROCEDURE Dim.CargaCursoLMSBrightspace;
GO

CREATE PROCEDURE Dim.CargaCursoLMSBrightspace
    @CuentaIntegracionLMSId INT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @TimeZoneId INT;
    SET @TimeZoneId = (SELECT TimeZoneId FROM Shiny.CuentaIntegracionLMS WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId);
    IF @TimeZoneId IS NULL
        THROW 50002, 'Shiny.CuentaIntegracionLMS.TimeZoneId es NULL para la cuenta.', 1;

    IF NOT EXISTS (SELECT 1 FROM Hist.BrightspaceOrgUnitDescendiente WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId)
        THROW 50003, 'Hist.BrightspaceOrgUnitDescendiente no tiene filas para la cuenta (falta el backfill).', 1;

    IF NOT EXISTS (SELECT 1 FROM Shiny.JerarquiaOrgUnitLMS WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId AND Activa = 1)
        THROW 50004, 'La cuenta no tiene tipos configurados en Shiny.JerarquiaOrgUnitLMS.', 1;

    /* 1. Ultima version de cada OrgUnit */
    IF OBJECT_ID('tempdb..#OrgUnitUlt') IS NOT NULL DROP TABLE #OrgUnitUlt;
    CREATE TABLE #OrgUnitUlt WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT *
    FROM (SELECT h.*, ROW_NUMBER() OVER (PARTITION BY h.OrgUnitId ORDER BY h.[Version] DESC) AS rn
          FROM Hist.BrightspaceOrgUnit h
          WHERE h.CuentaIntegracionLMSId = @CuentaIntegracionLMSId) x
    WHERE x.rn = 1;

    /* 2. Ancestros de cada curso, segun la jerarquia configurada para la cuenta */
    IF OBJECT_ID('tempdb..#Ancestros') IS NOT NULL DROP TABLE #Ancestros;
    CREATE TABLE #Ancestros WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT  d.DescendantOrgUnitId AS OrgUnitId,
            MAX(CASE WHEN j.Atributo = 'PERIODO'      THEN a.OrgUnitId END) AS PeriodoLMSIdOrigen,
            MAX(CASE WHEN j.Atributo = 'SUBPERIODO'   THEN a.OrgUnitId END) AS SubPeriodoLMSIdOrigen,
            MAX(CASE WHEN j.Atributo = 'TIPO_CARRERA' THEN a.Nombre END)    AS TipoCarrera,
            MAX(CASE WHEN j.Atributo = 'CARRERA'      THEN a.Nombre END)    AS Carrera,
            MAX(CASE WHEN j.Atributo = 'FACULTAD'     THEN a.Nombre END)    AS Facultad,
            MAX(CASE WHEN j.Atributo = 'ESCUELA'      THEN a.Nombre END)    AS Escuela
    FROM Hist.BrightspaceOrgUnitDescendiente d
    JOIN #OrgUnitUlt a
      ON a.OrgUnitId = d.OrgUnitId
     AND a.EsEliminado = 0
    JOIN Shiny.JerarquiaOrgUnitLMS j
      ON j.CuentaIntegracionLMSId = @CuentaIntegracionLMSId
     AND j.Activa = 1
     AND j.TipoOrgUnit = a.TipoOrgUnit
     AND (j.PatronNombre IS NULL OR a.Nombre LIKE j.PatronNombre)
    WHERE d.CuentaIntegracionLMSId = @CuentaIntegracionLMSId
      AND d.OrgUnitId <> d.DescendantOrgUnitId
    GROUP BY d.DescendantOrgUnitId;

    /* 3. Fuente con hora local */
    IF OBJECT_ID('tempdb..#CursoSrc') IS NOT NULL DROP TABLE #CursoSrc;
    CREATE TABLE #CursoSrc WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT  c.CuentaIntegracionLMSId,
            c.OrgUnitId                                                         AS CursoLMSIdOrigen,
            c.Codigo                                                            AS CursoLMSCodigo,
            c.Nombre                                                            AS CursoLMSNombre,
            CAST(DATEADD(HOUR, tzi.Offset, c.FechaInicioUTC)   AS DATETIME2(3)) AS CursoLMSFechaInicio,
            CAST(DATEADD(HOUR, tzf.Offset, c.FechaFinUTC)      AS DATETIME2(3)) AS CursoLMSFechaFin,
            CAST(DATEADD(HOUR, tzc.Offset, c.FechaCreacionUTC) AS DATETIME2(3)) AS CursoLMSFechaCreacion,
            CAST(CASE WHEN c.EsActivo = 1 AND c.EsEliminado = 0 THEN 1 ELSE 0 END AS BIT) AS CursoLMSActivo,
            an.PeriodoLMSIdOrigen,
            an.SubPeriodoLMSIdOrigen,
            CAST(an.TipoCarrera AS VARCHAR(1000))                               AS TipoCarrera,
            CAST(an.Carrera AS VARCHAR(1000))                                   AS Carrera,
            CAST(an.Facultad AS VARCHAR(1000))                                  AS Facultad,
            CAST(an.Escuela AS VARCHAR(1000))                                   AS Escuela,
            CAST(CONCAT(c.CuentaIntegracionLMSId, '_', c.OrgUnitId) AS VARCHAR(32)) AS BusinessKey
    FROM #OrgUnitUlt c
    LEFT JOIN #Ancestros an ON an.OrgUnitId = c.OrgUnitId
    LEFT JOIN Dim.TimeZonePeriod tzi ON tzi.TimeZoneId = @TimeZoneId AND c.FechaInicioUTC   >= tzi.StartDateUTC AND c.FechaInicioUTC   < tzi.EndDateUTC
    LEFT JOIN Dim.TimeZonePeriod tzf ON tzf.TimeZoneId = @TimeZoneId AND c.FechaFinUTC      >= tzf.StartDateUTC AND c.FechaFinUTC      < tzf.EndDateUTC
    LEFT JOIN Dim.TimeZonePeriod tzc ON tzc.TimeZoneId = @TimeZoneId AND c.FechaCreacionUTC >= tzc.StartDateUTC AND c.FechaCreacionUTC < tzc.EndDateUTC
    WHERE c.TipoOrgUnit = 'Course Offering';

    DECLARE @Existentes BIGINT, @Cambiados BIGINT;
    SET @Existentes = (SELECT COUNT_BIG(*) FROM Dim.CursoLMS_V2 WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId);

    /* 4. Cursos que cambiaron */
    IF OBJECT_ID('tempdb..#Cambios') IS NOT NULL DROP TABLE #Cambios;
    CREATE TABLE #Cambios WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT s.*
    FROM #CursoSrc s
    JOIN Dim.CursoLMS_V2 t
      ON t.CuentaIntegracionLMSId = s.CuentaIntegracionLMSId
     AND t.CursoLMSIdOrigen       = s.CursoLMSIdOrigen
    WHERE ISNULL(t.CursoLMSCodigo, '')            <> ISNULL(s.CursoLMSCodigo, '')
       OR ISNULL(t.CursoLMSNombre, '')            <> ISNULL(s.CursoLMSNombre, '')
       OR ISNULL(t.CursoLMSFechaInicio, '19000101')   <> ISNULL(s.CursoLMSFechaInicio, '19000101')
       OR ISNULL(t.CursoLMSFechaFin, '19000101')      <> ISNULL(s.CursoLMSFechaFin, '19000101')
       OR ISNULL(t.CursoLMSFechaCreacion, '19000101') <> ISNULL(s.CursoLMSFechaCreacion, '19000101')
       OR t.CursoLMSActivo                        <> s.CursoLMSActivo
       OR ISNULL(t.PeriodoLMSIdOrigen, -1)        <> ISNULL(s.PeriodoLMSIdOrigen, -1)
       OR ISNULL(t.SubPeriodoLMSIdOrigen, -1)     <> ISNULL(s.SubPeriodoLMSIdOrigen, -1)
       OR ISNULL(t.TipoCarrera, '')               <> ISNULL(s.TipoCarrera, '')
       OR ISNULL(t.Carrera, '')                   <> ISNULL(s.Carrera, '')
       OR ISNULL(t.Facultad, '')                  <> ISNULL(s.Facultad, '')
       OR ISNULL(t.Escuela, '')                   <> ISNULL(s.Escuela, '');
    SET @Cambiados = (SELECT COUNT_BIG(*) FROM #Cambios);

    BEGIN TRY
        BEGIN TRANSACTION;

        UPDATE Dim.CursoLMS_V2
        SET    CursoLMSCodigo        = c.CursoLMSCodigo,
               CursoLMSNombre        = c.CursoLMSNombre,
               CursoLMSFechaInicio   = c.CursoLMSFechaInicio,
               CursoLMSFechaFin      = c.CursoLMSFechaFin,
               CursoLMSFechaCreacion = c.CursoLMSFechaCreacion,
               CursoLMSActivo        = c.CursoLMSActivo,
               PeriodoLMSIdOrigen    = c.PeriodoLMSIdOrigen,
               SubPeriodoLMSIdOrigen = c.SubPeriodoLMSIdOrigen,
               TipoCarrera           = c.TipoCarrera,
               Carrera               = c.Carrera,
               Facultad              = c.Facultad,
               Escuela               = c.Escuela,
               ModifiedOn            = GETDATE()
        FROM   #Cambios c
        WHERE  Dim.CursoLMS_V2.CuentaIntegracionLMSId = c.CuentaIntegracionLMSId
          AND  Dim.CursoLMS_V2.CursoLMSIdOrigen       = c.CursoLMSIdOrigen;

        INSERT INTO Dim.CursoLMS_V2
               (CuentaIntegracionLMSId, CursoLMSIdOrigen, CursoLMSCodigo, CursoLMSNombre,
                CursoLMSFechaInicio, CursoLMSFechaFin, CursoLMSFechaCreacion, CursoLMSActivo,
                PeriodoLMSIdOrigen, SubPeriodoLMSIdOrigen, TipoCarrera, Carrera, Facultad, Escuela,
                PipelineId, BusinessKey, CreatedOn, ModifiedOn)
        SELECT  s.CuentaIntegracionLMSId, s.CursoLMSIdOrigen, s.CursoLMSCodigo, s.CursoLMSNombre,
                s.CursoLMSFechaInicio, s.CursoLMSFechaFin, s.CursoLMSFechaCreacion, s.CursoLMSActivo,
                s.PeriodoLMSIdOrigen, s.SubPeriodoLMSIdOrigen, s.TipoCarrera, s.Carrera, s.Facultad, s.Escuela,
                NULL, s.BusinessKey, GETDATE(), GETDATE()
        FROM #CursoSrc s
        WHERE NOT EXISTS (SELECT 1 FROM Dim.CursoLMS_V2 t
                          WHERE t.CuentaIntegracionLMSId = s.CuentaIntegracionLMSId
                            AND t.CursoLMSIdOrigen       = s.CursoLMSIdOrigen);

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH

    SELECT 'Dim.CursoLMS_V2' AS Tabla, @CuentaIntegracionLMSId AS CuentaIntegracionLMSId,
           (SELECT COUNT_BIG(*) FROM #CursoSrc) AS CursosEnFuente,
           @Cambiados AS CursosActualizados,
           (SELECT COUNT_BIG(*) FROM Dim.CursoLMS_V2 WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId) - @Existentes AS CursosNuevos;
END
GO
