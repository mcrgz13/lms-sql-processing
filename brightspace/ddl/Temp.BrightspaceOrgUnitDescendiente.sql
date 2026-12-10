/* Temp.BrightspaceOrgUnitDescendiente - tabla de paso de "Descendientes de la unidad de organizacion".
   Tambien llega como diferencial diario: por eso se acumula en Hist.BrightspaceOrgUnitDescendiente. */
CREATE TABLE Temp.BrightspaceOrgUnitDescendiente
(
    CuentaIntegracionLMSId INT          NOT NULL,
    OrgUnitId              NVARCHAR(50) NULL,
    DescendantOrgUnitId    NVARCHAR(50) NULL,
    CargadoEn              DATETIME2(3) NOT NULL
)
WITH (DISTRIBUTION = ROUND_ROBIN, HEAP);
