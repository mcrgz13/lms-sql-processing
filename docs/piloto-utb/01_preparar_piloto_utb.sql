/*
=====================================================================================
 01 - Preparar estructura para el piloto UTB (cuenta 21 -> universidades 41, 42, 43)
 Synapse dedicated pool (produccion). Fecha: 2026-12-09
=====================================================================================
Que hace:
  1. Respalda Dim.CursoLMS_V2 (hoy: 32,507 filas de prueba de ULATINA, cuenta 28) y la
     recrea con IDENTITY sembrado en 100,000,000 para que sus llaves NO choquen con
     Dim.CursoLMS (IDs 1,139 - 787,467) en las vistas de transicion (UNION).
     Hoy 8,996 CursoLMSId de Shiny.CursoAcademicoLMS tambien existen en la V2.
  2. Agrega Shiny.CuentaUniversidadLMS.ModeloV2 (0 = vistas leen tablas actuales,
     1 = vistas leen tablas _V2).
  3. Agrega la universidad 48 (UDEM Diplomados) a la cuenta 54 (UDEM), la unica
     universidad "escondida" que falta en Shiny.CuentaUniversidadLMS.

Que NO hace:
  - No toca Shiny.CursoAcademicoLMS, Shiny.CuentaIntegracionLMS ni las vistas vw_.
    Shiny.CursoAcademicoLMS ya esta en uso por vw_LMSCurso, vw_LMSInscripcion,
    vw_LMSEncuesta, vw_LMSEncuestaComentario, vw_LMSEncuestaParticipante y vw_Materia.

Ejecutar bloque por bloque. Cada bloque tiene su validacion.
=====================================================================================
*/

-------------------------------------------------------------------------------------
-- 0) PRE-CHECKS (solo lectura). Si algo no coincide, detenerse.
-------------------------------------------------------------------------------------

-- 0.1 Nadie debe leer Dim.CursoLMS_V2 (esperado: 0 filas)
SELECT s.name + '.' + o.name AS objeto, o.type_desc
FROM sys.sql_modules m
JOIN sys.objects o ON o.object_id = m.object_id
JOIN sys.schemas s ON s.schema_id = o.schema_id
WHERE m.definition LIKE '%CursoLMS_V2%';

-- 0.2 Contenido actual de la V2 (esperado: cuenta 28, 32,507 filas, IDs 1 - 105,346)
SELECT CuentaIntegracionLMSId, COUNT(*) AS cursos, MIN(CursoLMSId) AS mn, MAX(CursoLMSId) AS mx
FROM Dim.CursoLMS_V2
GROUP BY CuentaIntegracionLMSId;

-- 0.3 La columna ModeloV2 no debe existir todavia (esperado: 0 filas)
SELECT name FROM sys.columns
WHERE object_id = OBJECT_ID('Shiny.CuentaUniversidadLMS') AND name = 'ModeloV2';


-------------------------------------------------------------------------------------
-- 1) Respaldar y recrear Dim.CursoLMS_V2 con llaves fuera del rango actual
-------------------------------------------------------------------------------------

RENAME OBJECT Dim.CursoLMS_V2 TO CursoLMS_V2_bak20261209;

CREATE TABLE [Dim].[CursoLMS_V2] (
	[CursoLMSId]              BIGINT IDENTITY(100000000, 1) NOT NULL,
	[CuentaIntegracionLMSId]  INT NOT NULL,
	[CursoLMSIdOrigen]        BIGINT NOT NULL,
	[CursoLMSCodigo]          VARCHAR(100) NULL,
	[CursoLMSNombre]          VARCHAR(1000) NULL,
	[CursoLMSFechaInicio]     DATETIME2(3) NULL,
	[CursoLMSFechaFin]        DATETIME2(3) NULL,
	[CursoLMSFechaCreacion]   DATETIME2(3) NULL,
	[CursoLMSActivo]          BIT NOT NULL,
	[PeriodoLMSIdOrigen]      BIGINT NULL,
	[SubPeriodoLMSIdOrigen]   BIGINT NULL,
	[TipoCarrera]             VARCHAR(1000) NULL,
	[Carrera]                 VARCHAR(1000) NULL,
	[Facultad]                VARCHAR(1000) NULL,
	[Escuela]                 VARCHAR(1000) NULL,
	[PipelineId]              INT NULL,
	[BusinessKey]             VARCHAR(32) NULL,
	[CreatedOn]               DATETIME NULL,
	[ModifiedOn]              DATETIME NULL
)
WITH (
	DISTRIBUTION = REPLICATE,
	HEAP
);

-- 1.1 Validacion: tabla nueva vacia y respaldo con las 32,507 filas
SELECT 'CursoLMS_V2' AS tabla, COUNT_BIG(*) AS filas FROM Dim.CursoLMS_V2
UNION ALL
SELECT 'CursoLMS_V2_bak20261209', COUNT_BIG(*) FROM Dim.CursoLMS_V2_bak20261209;

-- 1.2 Prueba del seed (opcional): insertar y borrar una fila ficticia; el ID debe ser >= 100000000
-- INSERT INTO Dim.CursoLMS_V2 (CuentaIntegracionLMSId, CursoLMSIdOrigen, CursoLMSActivo) VALUES (-1, -1, 0);
-- SELECT CursoLMSId FROM Dim.CursoLMS_V2 WHERE CuentaIntegracionLMSId = -1;
-- DELETE FROM Dim.CursoLMS_V2 WHERE CuentaIntegracionLMSId = -1;


-------------------------------------------------------------------------------------
-- 2) Bandera de transicion por universidad
-------------------------------------------------------------------------------------

ALTER TABLE Shiny.CuentaUniversidadLMS ADD ModeloV2 BIT NULL;

UPDATE Shiny.CuentaUniversidadLMS SET ModeloV2 = 0;

-- 2.1 Validacion: 30 filas, todas en 0
SELECT ModeloV2, COUNT(*) AS filas FROM Shiny.CuentaUniversidadLMS GROUP BY ModeloV2;


-------------------------------------------------------------------------------------
-- 3) Universidad escondida faltante: 48 UDEM Diplomados en la cuenta 54 (UDEM, Canvas)
--    (hoy se carga dentro de las queries de la 47 via @UDEMDiplomados = 48)
-------------------------------------------------------------------------------------

INSERT INTO Shiny.CuentaUniversidadLMS (CuentaIntegracionLMSId, UniversidadId, ModeloV2)
SELECT 54, 48, 0
WHERE NOT EXISTS (SELECT 1 FROM Shiny.CuentaUniversidadLMS WHERE CuentaIntegracionLMSId = 54 AND UniversidadId = 48);

-- 3.1 Validacion: cuenta 54 con 47 y 48; total 31 filas
SELECT CuentaIntegracionLMSId, UniversidadId, ModeloV2
FROM Shiny.CuentaUniversidadLMS
WHERE CuentaIntegracionLMSId = 54;

SELECT COUNT(*) AS total FROM Shiny.CuentaUniversidadLMS;


-------------------------------------------------------------------------------------
-- ROLLBACK (solo si hay que deshacer)
-------------------------------------------------------------------------------------
/*
DROP TABLE Dim.CursoLMS_V2;
RENAME OBJECT Dim.CursoLMS_V2_bak20261209 TO CursoLMS_V2;

DELETE FROM Shiny.CuentaUniversidadLMS WHERE CuentaIntegracionLMSId = 54 AND UniversidadId = 48;

ALTER TABLE Shiny.CuentaUniversidadLMS DROP COLUMN ModeloV2;
*/
