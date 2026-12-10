/* Shiny.CuentaIntegracionLMS + TimeZoneId
   Zona horaria del LMS de la cuenta. Una cuenta puede tener universidades en zonas distintas
   (cuenta 55: tz 1 y 2) y Dim.CursoLMS_V2 no tiene universidad, asi que la hora local del curso
   es la de la cuenta. Correr por lotes (GO). */
ALTER TABLE Shiny.CuentaIntegracionLMS ADD TimeZoneId INT NULL;
GO

IF OBJECT_ID('tempdb..#tz') IS NOT NULL DROP TABLE #tz;
CREATE TABLE #tz WITH (DISTRIBUTION = ROUND_ROBIN, HEAP) AS
SELECT cu.CuentaIntegracionLMSId, MIN(u.TimeZoneId) AS TimeZoneId, COUNT(DISTINCT u.TimeZoneId) AS Zonas
FROM Shiny.CuentaUniversidadLMS cu
JOIN Dim.Universidad u ON u.UniversidadId = cu.UniversidadId
GROUP BY cu.CuentaIntegracionLMSId;

UPDATE Shiny.CuentaIntegracionLMS
SET    TimeZoneId = #tz.TimeZoneId
FROM   #tz
WHERE  Shiny.CuentaIntegracionLMS.CuentaIntegracionLMSId = #tz.CuentaIntegracionLMSId;

-- Revisar a mano las cuentas con mas de una zona (hoy: 55). Se tomo la menor.
SELECT c.CuentaIntegracionLMSId, c.CuentaIntegracionLMSCodigo, c.TimeZoneId, t.Zonas
FROM Shiny.CuentaIntegracionLMS c LEFT JOIN #tz t ON t.CuentaIntegracionLMSId = c.CuentaIntegracionLMSId
ORDER BY t.Zonas DESC, c.CuentaIntegracionLMSId;
GO

/* Rollback: ALTER TABLE Shiny.CuentaIntegracionLMS DROP COLUMN TimeZoneId; */
