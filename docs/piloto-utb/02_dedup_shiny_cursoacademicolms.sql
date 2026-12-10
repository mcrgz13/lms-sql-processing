/*
=====================================================================================
 02 - Quitar duplicados de Shiny.CursoAcademicoLMS
 Synapse dedicated pool (produccion). Fecha: 2026-12-09
=====================================================================================
Problema:
  Grano declarado: CursoLMSId + UniversidadId. Hoy hay 92,265 filas para 85,281 pares
  (2,253 cursos con mas de una fila ActivoAPM = 1). Como Fact.vw_LMSInscripcion une por
  CursoLMSId, la vista devuelve 1,001,168 filas cuando las inscripciones reales con curso
  activo son 945,290 (+55,878 filas, ~6%).

Origen:
  Las 21 queries de carga (Canvas: DimRolLMS SourceQuery2; Brightspace: FactInscripcionLMS
  SourceQuery2) insertan desde #Final solo si el curso no existe, pero #Final puede traer
  varias filas por curso (varios ciclos/profesores o filas repetidas) en la misma corrida.
  ActivoAPM solo se prende (Materia + Ciclo en Fact.Materia) y nunca se apaga.
  -> Despues de esta limpieza los cursos existentes ya no se vuelven a duplicar (el insert
     los salta); solo los cursos NUEVOS pueden entrar duplicados. Ver bloque 5 (monitoreo).

Regla para quedarse con una fila por CursoLMSId + UniversidadId (en este orden):
  1. ActivoAPM = 1 (el ciclo/materia tiene inscripciones en APM).
  2. El ciclo con mas inscripciones del curso en Fact.InscripcionLMS.
  3. Con profesor y con materia antes que sin ellos.
  4. La mas recientemente modificada / creada.

Ejecutar bloque por bloque.
=====================================================================================
*/

-------------------------------------------------------------------------------------
-- 0) LINEA BASE (solo lectura). Esperado al 2026-12-09:
--    filas 92,265 | pares 85,281 | vista 1,001,168 | reales 945,290
-------------------------------------------------------------------------------------
SELECT
	(SELECT COUNT_BIG(*) FROM Shiny.CursoAcademicoLMS) AS filas,
	(SELECT COUNT_BIG(*) FROM (SELECT DISTINCT CursoLMSId, UniversidadId FROM Shiny.CursoAcademicoLMS) x) AS pares,
	(SELECT COUNT_BIG(*) FROM Fact.vw_LMSInscripcion) AS filas_vista_inscripcion,
	(SELECT COUNT_BIG(*) FROM Fact.InscripcionLMS ins
	  WHERE ins.Status = 1
	    AND EXISTS (SELECT 1 FROM Shiny.CursoAcademicoLMS a WHERE a.CursoLMSId = ins.CursoLMSId AND a.ActivoAPM = 1)) AS inscripciones_reales;


-------------------------------------------------------------------------------------
-- 1) Respaldo completo en Wip
-------------------------------------------------------------------------------------
CREATE TABLE Wip.CursoAcademicoLMS_bak20261209
WITH (DISTRIBUTION = ROUND_ROBIN, HEAP)
AS SELECT * FROM Shiny.CursoAcademicoLMS;

-- 1.1 Validacion: 92,265 filas
SELECT COUNT_BIG(*) AS filas_respaldo FROM Wip.CursoAcademicoLMS_bak20261209;


-------------------------------------------------------------------------------------
-- 2) Construir la version sin duplicados en Wip
-------------------------------------------------------------------------------------
CREATE TABLE Wip.CursoAcademicoLMS_dedup
WITH (DISTRIBUTION = ROUND_ROBIN, HEAP)
AS
WITH InscPorCiclo AS (
	SELECT ins.CursoLMSId, cd.CicloId, COUNT_BIG(*) AS inscripciones
	FROM Fact.InscripcionLMS AS ins
	JOIN Dim.CicloDia AS cd ON cd.CicloDiaId = ins.CicloDiaId
	WHERE ins.Status = 1
	GROUP BY ins.CursoLMSId, cd.CicloId
),
Rankeado AS (
	SELECT a.*,
		ROW_NUMBER() OVER (
			PARTITION BY a.CursoLMSId, a.UniversidadId
			ORDER BY
				ISNULL(CAST(a.ActivoAPM AS INT), 0) DESC,
				ISNULL(i.inscripciones, 0) DESC,
				CASE WHEN a.ProfesorId IS NULL THEN 1 ELSE 0 END,
				CASE WHEN a.MateriaId  IS NULL THEN 1 ELSE 0 END,
				a.ModifiedOn DESC,
				a.CreatedOn DESC
		) AS rn
	FROM Shiny.CursoAcademicoLMS AS a
	LEFT JOIN InscPorCiclo AS i
		ON i.CursoLMSId = a.CursoLMSId AND i.CicloId = a.CicloId
)
SELECT CursoLMSId, UniversidadId, CicloId, MateriaId, ProgramaId, ProfesorId,
	ReglaUniversidad, ReglaMateria, ReglaPrograma, ReglaProfesor,
	CreatedOn, ModifiedOn, ActivoAPM
FROM Rankeado
WHERE rn = 1;

-- 2.1 Validacion: 85,281 filas y 0 duplicados
SELECT COUNT_BIG(*) AS filas_dedup,
	COUNT_BIG(*) - COUNT_BIG(DISTINCT CAST(CursoLMSId AS VARCHAR(30)) + '_' + CAST(UniversidadId AS VARCHAR(10))) AS duplicados
FROM Wip.CursoAcademicoLMS_dedup;

-- 2.2 Revisar a mano algunos de los 399 cursos que cambiaban de ciclo: que fila se queda
SELECT TOP 50 b.CursoLMSId, b.UniversidadId, b.CicloId, b.ProfesorId, b.ActivoAPM,
	CASE WHEN d.CicloId = b.CicloId AND ISNULL(d.ProfesorId,-1) = ISNULL(b.ProfesorId,-1) THEN 'SE QUEDA' ELSE '' END AS resultado
FROM Wip.CursoAcademicoLMS_bak20261209 AS b
JOIN Wip.CursoAcademicoLMS_dedup AS d ON d.CursoLMSId = b.CursoLMSId AND d.UniversidadId = b.UniversidadId
WHERE b.CursoLMSId IN (
	SELECT CursoLMSId FROM Wip.CursoAcademicoLMS_bak20261209
	WHERE ActivoAPM = 1 GROUP BY CursoLMSId HAVING COUNT(DISTINCT CicloId) > 1)
ORDER BY b.CursoLMSId, b.CicloId;


-------------------------------------------------------------------------------------
-- 3) Reemplazar el contenido (mismo objeto: las vistas no se tocan)
-------------------------------------------------------------------------------------
BEGIN TRANSACTION;

DELETE FROM Shiny.CursoAcademicoLMS;

INSERT INTO Shiny.CursoAcademicoLMS (
	CursoLMSId, UniversidadId, CicloId, MateriaId, ProgramaId, ProfesorId,
	ReglaUniversidad, ReglaMateria, ReglaPrograma, ReglaProfesor,
	CreatedOn, ModifiedOn, ActivoAPM)
SELECT CursoLMSId, UniversidadId, CicloId, MateriaId, ProgramaId, ProfesorId,
	ReglaUniversidad, ReglaMateria, ReglaPrograma, ReglaProfesor,
	CreatedOn, ModifiedOn, ActivoAPM
FROM Wip.CursoAcademicoLMS_dedup;

-- Debe dar 85,281. Si no, ROLLBACK.
SELECT COUNT_BIG(*) AS filas FROM Shiny.CursoAcademicoLMS;

COMMIT;   -- o ROLLBACK;


-------------------------------------------------------------------------------------
-- 4) Validacion despues
--    Esperado: filas = pares = 85,281 | filas_vista_inscripcion = inscripciones_reales (~945,290)
-------------------------------------------------------------------------------------
SELECT
	(SELECT COUNT_BIG(*) FROM Shiny.CursoAcademicoLMS) AS filas,
	(SELECT COUNT_BIG(*) FROM (SELECT DISTINCT CursoLMSId, UniversidadId FROM Shiny.CursoAcademicoLMS) x) AS pares,
	(SELECT COUNT_BIG(*) FROM Fact.vw_LMSInscripcion) AS filas_vista_inscripcion,
	(SELECT COUNT_BIG(*) FROM Fact.InscripcionLMS ins
	  WHERE ins.Status = 1
	    AND EXISTS (SELECT 1 FROM Shiny.CursoAcademicoLMS a WHERE a.CursoLMSId = ins.CursoLMSId AND a.ActivoAPM = 1)) AS inscripciones_reales;

-- 4.1 Cuantas filas cambia el cubo por universidad (antes vs despues de la vista)
--     Ejecutar antes del bloque 3 guardando el resultado, y despues para comparar.
SELECT UniversidadId, COUNT_BIG(*) AS filas FROM Fact.vw_LMSInscripcion GROUP BY UniversidadId;

-- Despues: procesar las particiones LMS del cubo.


-------------------------------------------------------------------------------------
-- 5) MONITOREO diario hasta corregir las queries de carga (esperado: 0 filas)
--    Solo cursos nuevos pueden volver a entrar duplicados.
-------------------------------------------------------------------------------------
SELECT UniversidadId, CursoLMSId, COUNT(*) AS filas, MIN(CreatedOn) AS creado
FROM Shiny.CursoAcademicoLMS
GROUP BY UniversidadId, CursoLMSId
HAVING COUNT(*) > 1;


-------------------------------------------------------------------------------------
-- ROLLBACK (si hay que regresar al estado original)
-------------------------------------------------------------------------------------
/*
BEGIN TRANSACTION;
DELETE FROM Shiny.CursoAcademicoLMS;
INSERT INTO Shiny.CursoAcademicoLMS (
	CursoLMSId, UniversidadId, CicloId, MateriaId, ProgramaId, ProfesorId,
	ReglaUniversidad, ReglaMateria, ReglaPrograma, ReglaProfesor,
	CreatedOn, ModifiedOn, ActivoAPM)
SELECT CursoLMSId, UniversidadId, CicloId, MateriaId, ProgramaId, ProfesorId,
	ReglaUniversidad, ReglaMateria, ReglaPrograma, ReglaProfesor,
	CreatedOn, ModifiedOn, ActivoAPM
FROM Wip.CursoAcademicoLMS_bak20261209;
COMMIT;
*/

-- Limpieza cuando todo este validado:
-- DROP TABLE Wip.CursoAcademicoLMS_dedup;
-- DROP TABLE Wip.CursoAcademicoLMS_bak20261209;   -- despues de unos dias
