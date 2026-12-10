/* Configuracion de la cuenta 21 - UTB (Brightspace, UTB_Pregrado_Posgrados_Diplomados) -> 41 UTPG, 42 UTME, 43 UTEC
   Documentacion: docs/reglas/UTB_41_42_43.md
   Idempotente: borra y vuelve a insertar la configuracion de la cuenta. */
DECLARE @Cuenta INT = 21;

-- Reglas de resolucion
DELETE FROM Shiny.ReglaUniversidadLMS WHERE CuentaIntegracionLMSId = @Cuenta;
INSERT INTO Shiny.ReglaUniversidadLMS VALUES (@Cuenta, 'UNIVERSIDAD', 'COURSE_KEY_APM', 1, 1, 'OrgUnitId = grupo_lms en APM (UTPG->41, UTME->42, UTEC->43)', SYSDATETIME(), NULL);
INSERT INTO Shiny.ReglaUniversidadLMS VALUES (@Cuenta, 'UNIVERSIDAD', 'MATERIA_CLAVE',  2, 1, 'Prefijo del codigo antes de "_" sin guiones = MateriaClave sin guiones; la clave debe existir en una sola universidad de la cuenta', SYSDATETIME(), NULL);
INSERT INTO Shiny.ReglaUniversidadLMS VALUES (@Cuenta, 'MATERIA',     'COURSE_KEY_APM', 1, 1, 'materia_id del grupo_lms en APM', SYSDATETIME(), NULL);
INSERT INTO Shiny.ReglaUniversidadLMS VALUES (@Cuenta, 'MATERIA',     'MATERIA_CLAVE',  2, 1, 'Clave dentro de la universidad resuelta; desempate MateriaActiva desc, MateriaId asc', SYSDATETIME(), NULL);
INSERT INTO Shiny.ReglaUniversidadLMS VALUES (@Cuenta, 'CICLO',       'SEMESTER',       1, 1, 'Ancestro Semester con nombre AAAA-NN', SYSDATETIME(), NULL);
INSERT INTO Shiny.ReglaUniversidadLMS VALUES (@Cuenta, 'CICLO',       'CODIGO_CURSO',   2, 1, 'Sufijo del codigo _AAAANN', SYSDATETIME(), NULL);
INSERT INTO Shiny.ReglaUniversidadLMS VALUES (@Cuenta, 'CICLO',       'FECHA_INICIO',   3, 1, 'Inicio del curso (UTC) dentro de [fechainicioclases, fechafinclases)', SYSDATETIME(), NULL);

-- Jerarquia de unidades de organizacion (tipos reales de UTB, con acentos)
DELETE FROM Shiny.JerarquiaOrgUnitLMS WHERE CuentaIntegracionLMSId = @Cuenta;
INSERT INTO Shiny.JerarquiaOrgUnitLMS VALUES (@Cuenta, 'Semester',            'PERIODO',      '[0-9][0-9][0-9][0-9]-[0-9][0-9]', 1, SYSDATETIME(), NULL);
INSERT INTO Shiny.JerarquiaOrgUnitLMS VALUES (@Cuenta, 'Nivel de Formación',  'TIPO_CARRERA', NULL, 1, SYSDATETIME(), NULL);
INSERT INTO Shiny.JerarquiaOrgUnitLMS VALUES (@Cuenta, 'Área que Administra', 'CARRERA',      NULL, 1, SYSDATETIME(), NULL);
INSERT INTO Shiny.JerarquiaOrgUnitLMS VALUES (@Cuenta, 'Unidad Académica',    'FACULTAD',     NULL, 1, SYSDATETIME(), NULL);

-- Zona horaria (UTB usa la 2)
UPDATE Shiny.CuentaIntegracionLMS SET TimeZoneId = 2 WHERE CuentaIntegracionLMSId = @Cuenta;

SELECT 'reglas' tipo, COUNT(*) n FROM Shiny.ReglaUniversidadLMS WHERE CuentaIntegracionLMSId = @Cuenta
UNION ALL SELECT 'jerarquia', COUNT(*) FROM Shiny.JerarquiaOrgUnitLMS WHERE CuentaIntegracionLMSId = @Cuenta;
