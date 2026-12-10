/* Shiny.ReglaUniversidadLMS - catalogo de reglas de resolucion por cuenta (se mantiene a mano)
   Ambito  UNIVERSIDAD : da universidad
           MATERIA     : da materia dentro de la universidad resuelta
           CICLO       : da AAAA + NN; se busca en Dim.CicloDia de la universidad resuelta
   Orden menor gana. Activa = 0 apaga la regla sin borrarla.
   Reglas implementadas en common/procesos/Shiny.CargaCursoAcademicoLMS.sql:
     UNIVERSIDAD: COURSE_KEY_APM, MATERIA_CLAVE
     MATERIA    : COURSE_KEY_APM, MATERIA_CLAVE
     CICLO      : SEMESTER, CODIGO_CURSO, FECHA_INICIO
   Una regla nueva = su bloque en el proceso + su fila aqui. Documentacion de cada cuenta en docs/reglas/.
   Las filas de cada cuenta viven en <plataforma>/cuentas/<Cuenta>_<Nombre>.sql */
CREATE TABLE Shiny.ReglaUniversidadLMS
(
    CuentaIntegracionLMSId INT          NOT NULL,
    Ambito                 VARCHAR(20)  NOT NULL,
    Regla                  VARCHAR(50)  NOT NULL,
    Orden                  TINYINT      NOT NULL,
    Activa                 BIT          NOT NULL,
    Descripcion            VARCHAR(500) NULL,
    CreatedOn              DATETIME2(3) NOT NULL,
    ModifiedOn             DATETIME2(3) NULL
)
WITH (DISTRIBUTION = REPLICATE, HEAP);
