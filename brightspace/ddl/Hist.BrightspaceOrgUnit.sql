/* Hist.BrightspaceOrgUnit - ya existe en produccion. Referencia.
   Todas las versiones de cada OrgUnit por cuenta (fechas UTC). BusinessKey = <Cuenta>_<OrgUnitId>_<Version>. */
IF OBJECT_ID('Hist.BrightspaceOrgUnit') IS NULL
CREATE TABLE Hist.BrightspaceOrgUnit
(
    CuentaIntegracionLMSId INT           NOT NULL,
    OrgUnitId              BIGINT        NOT NULL,
    [Version]              BIGINT        NOT NULL,
    Organization           VARCHAR(100)  NULL,
    TipoOrgUnit            VARCHAR(100)  NOT NULL,
    Nombre                 VARCHAR(1000) NULL,
    Codigo                 VARCHAR(100)  NULL,
    EsActivo               BIT           NOT NULL,
    EsEliminado            BIT           NOT NULL,
    FechaCreacionUTC       DATETIME2(3)  NULL,
    FechaInicioUTC         DATETIME2(3)  NULL,
    FechaFinUTC            DATETIME2(3)  NULL,
    BusinessKey            VARCHAR(150)  NOT NULL,
    CreatedOn              DATETIME2(3)  NOT NULL,
    ModifiedOn             DATETIME2(3)  NULL
)
WITH (DISTRIBUTION = ROUND_ROBIN, CLUSTERED COLUMNSTORE INDEX);
