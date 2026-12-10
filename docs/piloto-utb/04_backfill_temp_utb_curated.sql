/* =====================================================================================
   04_backfill_temp_utb_curated.sql
   Backfill de la cuenta 21 (UTB): llena Temp con TODO lo acumulado en AP_Curated_Zone
   (las External Tables de UTB apuntan a Curated aunque se llamen StagedZone_*).
   Se corre UNA vez por cuenta al migrarla. El dia a dia lo hace ADF con el diferencial de AP_Staged_Zone.
   Patron: DELETE de la cuenta + INSERT (no toca otras cuentas).
   ===================================================================================== */
DECLARE @Cuenta INT = 21;

DELETE FROM Temp.BrightspaceOrgUnit WHERE CuentaIntegracionLMSId = @Cuenta;
INSERT INTO Temp.BrightspaceOrgUnit
       (CuentaIntegracionLMSId, OrgUnitId, Organization, [Type], Name, Code, StartDate, EndDate,
        IsActive, CreatedDate, IsDeleted, [Version], CargadoEn)
SELECT @Cuenta, OrgUnitId, Organization, [Type], Name, Code, StartDate, EndDate,
       IsActive, CreatedDate, IsDeleted, [Version], SYSDATETIME()
FROM ExternalTable.StagedZone_LMS_Brightspace_unidades_de_organizacion_UTB;

DELETE FROM Temp.BrightspaceOrgUnitDescendiente WHERE CuentaIntegracionLMSId = @Cuenta;
INSERT INTO Temp.BrightspaceOrgUnitDescendiente (CuentaIntegracionLMSId, OrgUnitId, DescendantOrgUnitId, CargadoEn)
SELECT @Cuenta, OrgUnitId, DescendantOrgUnitId, SYSDATETIME()
FROM ExternalTable.StagedZone_LMS_Brightspace_Descendientes_de_la_unidad_de_organizacion_UTB;

-- APM (estas si apuntan a AP_Staged_Zone): una tabla por universidad de la cuenta
DELETE FROM Temp.APMCursoLMS WHERE CuentaIntegracionLMSId = @Cuenta;
INSERT INTO Temp.APMCursoLMS (CuentaIntegracionLMSId, UniversidadId, CourseKey, MateriaId, CargadoEn)
SELECT DISTINCT @Cuenta, 41, CAST(grupo_lms AS VARCHAR(50)), CAST(materia_id AS BIGINT), SYSDATETIME()
FROM ExternalTable.StagedZone_CRM_APManager_programas_materias_leads_correos_UTPG WHERE grupo_lms IS NOT NULL;
INSERT INTO Temp.APMCursoLMS (CuentaIntegracionLMSId, UniversidadId, CourseKey, MateriaId, CargadoEn)
SELECT DISTINCT @Cuenta, 42, CAST(grupo_lms AS VARCHAR(50)), CAST(materia_id AS BIGINT), SYSDATETIME()
FROM ExternalTable.StagedZone_CRM_APManager_programas_materias_leads_correos_UTME WHERE grupo_lms IS NOT NULL;
INSERT INTO Temp.APMCursoLMS (CuentaIntegracionLMSId, UniversidadId, CourseKey, MateriaId, CargadoEn)
SELECT DISTINCT @Cuenta, 43, CAST(grupo_lms AS VARCHAR(50)), CAST(materia_id AS BIGINT), SYSDATETIME()
FROM ExternalTable.StagedZone_CRM_APManager_programas_materias_leads_correos_UTEC WHERE grupo_lms IS NOT NULL;

-- Esperado (2026-12-09): ~2,512 versiones de OrgUnit
SELECT 'Temp.BrightspaceOrgUnit' tabla, COUNT_BIG(*) filas FROM Temp.BrightspaceOrgUnit WHERE CuentaIntegracionLMSId = @Cuenta
UNION ALL SELECT 'Temp.BrightspaceOrgUnitDescendiente', COUNT_BIG(*) FROM Temp.BrightspaceOrgUnitDescendiente WHERE CuentaIntegracionLMSId = @Cuenta
UNION ALL SELECT 'Temp.APMCursoLMS', COUNT_BIG(*) FROM Temp.APMCursoLMS WHERE CuentaIntegracionLMSId = @Cuenta;
