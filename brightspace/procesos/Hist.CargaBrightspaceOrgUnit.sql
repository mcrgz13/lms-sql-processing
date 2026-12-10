/* =====================================================================================
   Hist.CargaBrightspaceOrgUnit @CuentaIntegracionLMSId
   Fuente : Temp.BrightspaceOrgUnit (la llena ADF con el DIFERENCIAL del dia desde AP_Staged_Zone;
            el backfill inicial se hace una vez desde AP_Curated_Zone)
   Destino: Hist.BrightspaceOrgUnit (todas las versiones; solo agrega las que no existen)
   Idempotente: BusinessKey = <Cuenta>_<OrgUnitId>_<Version>
   Fechas en UTC, tal como las entrega Brightspace.
   ===================================================================================== */
IF OBJECT_ID('Hist.CargaBrightspaceOrgUnit') IS NOT NULL DROP PROCEDURE Hist.CargaBrightspaceOrgUnit;
GO

CREATE PROCEDURE Hist.CargaBrightspaceOrgUnit
    @CuentaIntegracionLMSId INT
AS
BEGIN
    SET NOCOUNT ON;

    -- Un dia sin cambios en Brightspace deja Temp vacia para la cuenta: no es error, se reportan 0 versiones nuevas.
    IF OBJECT_ID('tempdb..#Src') IS NOT NULL DROP TABLE #Src;
    CREATE TABLE #Src WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT  t.CuentaIntegracionLMSId,
            CAST(t.OrgUnitId AS BIGINT)                                   AS OrgUnitId,
            CAST(t.[Version] AS BIGINT)                                   AS [Version],
            CAST(t.Organization AS VARCHAR(100))                          AS Organization,
            CAST(t.[Type] AS VARCHAR(100))                                AS TipoOrgUnit,
            CAST(LTRIM(RTRIM(t.Name)) AS VARCHAR(1000))                   AS Nombre,
            CAST(LTRIM(RTRIM(t.Code)) AS VARCHAR(100))                    AS Codigo,
            CAST(CASE WHEN t.IsActive  = 'True' THEN 1 ELSE 0 END AS BIT) AS EsActivo,
            CAST(CASE WHEN t.IsDeleted = 'True' THEN 1 ELSE 0 END AS BIT) AS EsEliminado,
            CAST(TRY_CAST(t.CreatedDate AS DATETIME2) AS DATETIME2(3))    AS FechaCreacionUTC,
            CAST(TRY_CAST(t.StartDate   AS DATETIME2) AS DATETIME2(3))    AS FechaInicioUTC,
            CAST(TRY_CAST(t.EndDate     AS DATETIME2) AS DATETIME2(3))    AS FechaFinUTC,
            CAST(CONCAT(t.CuentaIntegracionLMSId, '_', CAST(t.OrgUnitId AS BIGINT), '_', CAST(t.[Version] AS BIGINT)) AS VARCHAR(150)) AS BusinessKey,
            ROW_NUMBER() OVER (PARTITION BY CAST(t.OrgUnitId AS BIGINT), CAST(t.[Version] AS BIGINT) ORDER BY t.CargadoEn DESC) AS rn
    FROM Temp.BrightspaceOrgUnit t
    WHERE t.CuentaIntegracionLMSId = @CuentaIntegracionLMSId
      AND t.OrgUnitId IS NOT NULL
      AND t.[Version] IS NOT NULL;

    DECLARE @Antes BIGINT;
    SET @Antes = (SELECT COUNT_BIG(*) FROM Hist.BrightspaceOrgUnit WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId);

    INSERT INTO Hist.BrightspaceOrgUnit
           (CuentaIntegracionLMSId, OrgUnitId, [Version], Organization, TipoOrgUnit, Nombre, Codigo,
            EsActivo, EsEliminado, FechaCreacionUTC, FechaInicioUTC, FechaFinUTC, BusinessKey, CreatedOn, ModifiedOn)
    SELECT  s.CuentaIntegracionLMSId, s.OrgUnitId, s.[Version], s.Organization, s.TipoOrgUnit, s.Nombre, s.Codigo,
            s.EsActivo, s.EsEliminado, s.FechaCreacionUTC, s.FechaInicioUTC, s.FechaFinUTC, s.BusinessKey,
            SYSDATETIME(), SYSDATETIME()
    FROM #Src s
    WHERE s.rn = 1
      AND NOT EXISTS (SELECT 1 FROM Hist.BrightspaceOrgUnit h
                      WHERE h.CuentaIntegracionLMSId = s.CuentaIntegracionLMSId
                        AND h.BusinessKey = s.BusinessKey);

    SELECT 'Hist.BrightspaceOrgUnit' AS Tabla, @CuentaIntegracionLMSId AS CuentaIntegracionLMSId,
           (SELECT COUNT_BIG(*) FROM #Src WHERE rn = 1) AS VersionesEnFuente,
           (SELECT COUNT_BIG(*) FROM Hist.BrightspaceOrgUnit WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId) - @Antes AS VersionesNuevas;   -- @@ROWCOUNT no existe en dedicated pool
END
GO
