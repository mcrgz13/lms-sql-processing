/* Shiny.JerarquiaOrgUnitLMS - que tipo de unidad de organizacion es periodo, carrera, facultad, etc. en cada cuenta.
   Reemplaza los CASE por nombre de tipo de los procesos viejos
   ("WHEN uo3.[Type] IN ('Periodo','Semester','Cuatrimestre') ...", con acentos que no coincidian y dejaban
   la jerarquia o la universidad en NULL). Cada cuenta declara sus tipos; lo que no esta aqui no se usa.
   Atributo: PERIODO | SUBPERIODO | TIPO_CARRERA | CARRERA | FACULTAD | ESCUELA
   PatronNombre: filtro LIKE opcional sobre el nombre (ej. PERIODO solo con nombre AAAA-NN). */
CREATE TABLE Shiny.JerarquiaOrgUnitLMS
(
    CuentaIntegracionLMSId INT          NOT NULL,
    TipoOrgUnit            VARCHAR(100) NOT NULL,   -- tal como viene en Type (con acentos)
    Atributo               VARCHAR(30)  NOT NULL,
    PatronNombre           VARCHAR(100) NULL,
    Activa                 BIT          NOT NULL,
    CreatedOn              DATETIME2(3) NOT NULL,
    ModifiedOn             DATETIME2(3) NULL
)
WITH (DISTRIBUTION = REPLICATE, HEAP);
