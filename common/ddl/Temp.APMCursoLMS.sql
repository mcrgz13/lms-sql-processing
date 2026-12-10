/* Temp.APMCursoLMS - tabla de paso: grupo_lms -> materia por universidad, desde APM
   (StagedZone_CRM_APManager_programas_materias_leads_correos_<Acronimo>).
   La llena ADF por cuenta: DELETE de la cuenta + INSERT de las tablas APM de sus universidades. */
CREATE TABLE Temp.APMCursoLMS
(
    CuentaIntegracionLMSId INT          NOT NULL,
    UniversidadId          INT          NOT NULL,
    CourseKey              VARCHAR(50)  NULL,      -- grupo_lms
    MateriaId              BIGINT       NULL,
    CargadoEn              DATETIME2(3) NOT NULL
)
WITH (DISTRIBUTION = ROUND_ROBIN, HEAP);
