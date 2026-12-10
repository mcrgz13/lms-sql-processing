/* =====================================================================================
   Hist.CargaBrightspaceOrgUnitDescendiente @CuentaIntegracionLMSId
   Fuente : Temp.BrightspaceOrgUnitDescendiente (diferencial del dia desde AP_Staged_Zone)
   Destino: Hist.BrightspaceOrgUnitDescendiente (arbol acumulado de la cuenta)
   Solo agrega relaciones (ancestro, descendiente) que no existan. Idempotente.
   ===================================================================================== */
IF OBJECT_ID('Hist.CargaBrightspaceOrgUnitDescendiente') IS NOT NULL DROP PROCEDURE Hist.CargaBrightspaceOrgUnitDescendiente;
GO

CREATE PROCEDURE Hist.CargaBrightspaceOrgUnitDescendiente
    @CuentaIntegracionLMSId INT
AS
BEGIN
    SET NOCOUNT ON;

    IF OBJECT_ID('tempdb..#Src') IS NOT NULL DROP TABLE #Src;
    CREATE TABLE #Src WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
    SELECT DISTINCT
           t.CuentaIntegracionLMSId,
           CAST(t.OrgUnitId AS BIGINT)           AS OrgUnitId,
           CAST(t.DescendantOrgUnitId AS BIGINT) AS DescendantOrgUnitId
    FROM Temp.BrightspaceOrgUnitDescendiente t
    WHERE t.CuentaIntegracionLMSId = @CuentaIntegracionLMSId
      AND t.OrgUnitId IS NOT NULL
      AND t.DescendantOrgUnitId IS NOT NULL;

    DECLARE @Antes BIGINT;
    SET @Antes = (SELECT COUNT_BIG(*) FROM Hist.BrightspaceOrgUnitDescendiente WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId);

    INSERT INTO Hist.BrightspaceOrgUnitDescendiente (CuentaIntegracionLMSId, OrgUnitId, DescendantOrgUnitId, CreatedOn)
    SELECT s.CuentaIntegracionLMSId, s.OrgUnitId, s.DescendantOrgUnitId, SYSDATETIME()
    FROM #Src s
    WHERE NOT EXISTS (SELECT 1 FROM Hist.BrightspaceOrgUnitDescendiente h
                      WHERE h.CuentaIntegracionLMSId = s.CuentaIntegracionLMSId
                        AND h.OrgUnitId              = s.OrgUnitId
                        AND h.DescendantOrgUnitId    = s.DescendantOrgUnitId);

    SELECT 'Hist.BrightspaceOrgUnitDescendiente' AS Tabla, @CuentaIntegracionLMSId AS CuentaIntegracionLMSId,
           (SELECT COUNT_BIG(*) FROM #Src) AS RelacionesEnFuente,
           (SELECT COUNT_BIG(*) FROM Hist.BrightspaceOrgUnitDescendiente WHERE CuentaIntegracionLMSId = @CuentaIntegracionLMSId) - @Antes AS RelacionesNuevas;
END
GO
