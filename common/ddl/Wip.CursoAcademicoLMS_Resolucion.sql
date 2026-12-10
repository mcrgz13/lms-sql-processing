/* Wip.CursoAcademicoLMS_Resolucion - bitacora de resolucion: 1 fila por curso y cuenta con la regla que
   cruzo o el motivo de no cruzar (SIN_RESOLVER:*, FUERA_DE_VENTANA). La reescribe por cuenta
   Shiny.CargaCursoAcademicoLMS. Es la base de las validaciones contra la fuente. */
CREATE TABLE Wip.CursoAcademicoLMS_Resolucion
(
    CuentaIntegracionLMSId INT           NOT NULL,
    CursoLMSId             BIGINT        NOT NULL,
    CursoLMSIdOrigen       BIGINT        NOT NULL,
    CursoLMSCodigo         VARCHAR(100)  NULL,
    CursoLMSNombre         VARCHAR(1000) NULL,
    EsEliminado            BIT           NULL,
    FechaInicioUTC         DATETIME2(3)  NULL,
    PeriodoNombre          VARCHAR(1000) NULL,
    TipoCarrera            VARCHAR(1000) NULL,
    ClaveNorm              VARCHAR(100)  NULL,
    CicloCodigo            CHAR(6)       NULL,
    UniversidadId          INT           NULL,
    ReglaUniversidad       VARCHAR(150)  NULL,
    MateriaId              BIGINT        NULL,
    ReglaMateria           VARCHAR(150)  NULL,
    CicloAnio              INT           NULL,
    CicloNumero            INT           NULL,
    ReglaCiclo             VARCHAR(150)  NULL,
    CicloId                INT           NULL,
    FinClases              DATE          NULL,
    Estado                 VARCHAR(100)  NOT NULL,
    FechaCorte             DATE          NOT NULL,
    CreatedOn              DATETIME2(3)  NOT NULL
)
WITH (DISTRIBUTION = REPLICATE, HEAP);
