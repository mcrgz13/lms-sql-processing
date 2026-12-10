/* Dim.CursoLMS_V2 - ya existe en produccion (docs/piloto-utb/01_preparar_piloto_utb.sql). Referencia.
   1 fila por curso de la cuenta LMS; la universidad NO vive aqui (Shiny.CursoAcademicoLMS).
   IDENTITY desde 100,000,000 para no chocar con Dim.CursoLMS en las vistas de transicion (UNION). */
IF OBJECT_ID('Dim.CursoLMS_V2') IS NULL
CREATE TABLE Dim.CursoLMS_V2
(
    CursoLMSId             BIGINT IDENTITY(100000000, 1) NOT NULL,
    CuentaIntegracionLMSId INT           NOT NULL,
    CursoLMSIdOrigen       BIGINT        NOT NULL,
    CursoLMSCodigo         VARCHAR(100)  NULL,
    CursoLMSNombre         VARCHAR(1000) NULL,
    CursoLMSFechaInicio    DATETIME2(3)  NULL,      -- hora local de la cuenta
    CursoLMSFechaFin       DATETIME2(3)  NULL,
    CursoLMSFechaCreacion  DATETIME2(3)  NULL,
    CursoLMSActivo         BIT           NOT NULL,
    PeriodoLMSIdOrigen     BIGINT        NULL,
    SubPeriodoLMSIdOrigen  BIGINT        NULL,
    TipoCarrera            VARCHAR(1000) NULL,
    Carrera                VARCHAR(1000) NULL,
    Facultad               VARCHAR(1000) NULL,
    Escuela                VARCHAR(1000) NULL,
    PipelineId             INT           NULL,
    BusinessKey            VARCHAR(32)   NULL,
    CreatedOn              DATETIME      NULL,
    ModifiedOn             DATETIME      NULL
)
WITH (DISTRIBUTION = REPLICATE, HEAP);
