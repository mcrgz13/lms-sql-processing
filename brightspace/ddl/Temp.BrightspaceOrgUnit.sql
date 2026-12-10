/* Temp.BrightspaceOrgUnit - tabla de paso de "Unidades de organizacion" (BDS Brightspace).
   Diario: ADF copia el DIFERENCIAL del dia desde AP_Staged_Zone (DELETE de la cuenta + INSERT).
   Backfill: una sola vez desde AP_Curated_Zone (acumulado desde el historico inicial).
   Columnas en texto, como vienen del parquet; el proceso hace los CAST. */
CREATE TABLE Temp.BrightspaceOrgUnit
(
    CuentaIntegracionLMSId INT            NOT NULL,
    OrgUnitId              NVARCHAR(50)   NULL,
    Organization           NVARCHAR(200)  NULL,
    [Type]                 NVARCHAR(200)  NULL,
    Name                   NVARCHAR(1000) NULL,
    Code                   NVARCHAR(200)  NULL,
    StartDate              NVARCHAR(50)   NULL,
    EndDate                NVARCHAR(50)   NULL,
    IsActive               NVARCHAR(10)   NULL,
    CreatedDate            NVARCHAR(50)   NULL,
    IsDeleted              NVARCHAR(10)   NULL,
    [Version]              NVARCHAR(50)   NULL,
    CargadoEn              DATETIME2(3)   NOT NULL
)
WITH (DISTRIBUTION = ROUND_ROBIN, HEAP);
