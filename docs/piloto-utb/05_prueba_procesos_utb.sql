/* =====================================================================================
   05_prueba_procesos_utb.sql
   Prueba de los procesos contra lo que cargo el piloto (03). Como la data ya esta cargada,
   los procesos NO deben cambiar nada (salvo novedades de Brightspace/APM desde el 03).
   Antes: DDL de common/ y brightspace/, brightspace/cuentas/21_UTB.sql, procesos creados, 04_backfill.
   ===================================================================================== */

/* 1. Procesos en el orden en que los llamara ADF */
EXEC Hist.CargaBrightspaceOrgUnit             @CuentaIntegracionLMSId = 21;   -- esperado: VersionesNuevas = 0
EXEC Hist.CargaBrightspaceOrgUnitDescendiente @CuentaIntegracionLMSId = 21;   -- primera vez: carga todo el arbol
EXEC Dim.CargaCursoLMSBrightspace             @CuentaIntegracionLMSId = 21;   -- esperado: CursosActualizados = 0, CursosNuevos = 0
EXEC Shiny.CargaCursoAcademicoLMS             @CuentaIntegracionLMSId = 21, @FechaCorte = '2025-12-09';
                                              -- esperado: Cursos 578, CursosOK 175, Nuevos 0, Actualizados 0, PublicadosQueYaNoSonOK 0

/* 2. Resolucion nueva vs piloto, curso por curso (esperado: 0 filas)
      El piloto llamaba SIN_APM_NI_CLAVE a lo que el proceso llama SIN_UNIVERSIDAD. */
SELECT n.CursoLMSIdOrigen, n.CursoLMSCodigo,
       p.Estado p_estado, n.Estado n_estado,
       p.UniversidadId p_univ, n.UniversidadId n_univ,
       p.MateriaId p_mat, n.MateriaId n_mat,
       p.CicloId p_ciclo, n.CicloId n_ciclo,
       p.ReglaUniversidad p_ru, n.ReglaUniversidad n_ru,
       p.ReglaMateria p_rm, n.ReglaMateria n_rm,
       p.ReglaCiclo p_rc, n.ReglaCiclo n_rc
FROM Wip.CursoAcademicoLMS_Resolucion n
FULL JOIN Wip.CursoAcademicoLMS_UTB_Resolucion p ON p.CursoLMSId = n.CursoLMSId
WHERE ISNULL(n.CuentaIntegracionLMSId, 21) = 21
  AND (   n.CursoLMSId IS NULL OR p.CursoLMSId IS NULL
       OR REPLACE(p.Estado, 'SIN_APM_NI_CLAVE', 'SIN_UNIVERSIDAD') <> n.Estado
       OR ISNULL(p.UniversidadId, -1)    <> ISNULL(n.UniversidadId, -1)
       OR ISNULL(p.MateriaId, -1)        <> ISNULL(n.MateriaId, -1)
       OR ISNULL(p.CicloId, -1)          <> ISNULL(n.CicloId, -1)
       OR ISNULL(p.ReglaUniversidad, '') <> ISNULL(n.ReglaUniversidad, '')
       OR ISNULL(p.ReglaMateria, '')     <> ISNULL(n.ReglaMateria, '')
       OR ISNULL(p.ReglaCiclo, '')       <> ISNULL(n.ReglaCiclo, ''));

/* 3. Integridad (esperado: 578 / 578 / 175 / 0) */
SELECT 'Dim.CursoLMS_V2' m, COUNT_BIG(*) n FROM Dim.CursoLMS_V2 WHERE CuentaIntegracionLMSId = 21
UNION ALL SELECT 'Wip resolucion', COUNT_BIG(*) FROM Wip.CursoAcademicoLMS_Resolucion WHERE CuentaIntegracionLMSId = 21
UNION ALL SELECT 'Shiny V2 cuenta 21', COUNT_BIG(*) FROM Shiny.CursoAcademicoLMS s JOIN Dim.CursoLMS_V2 v ON v.CursoLMSId = s.CursoLMSId AND v.CuentaIntegracionLMSId = 21
UNION ALL SELECT 'Shiny duplicados', COUNT_BIG(*) FROM (SELECT CursoLMSId, UniversidadId FROM Shiny.CursoAcademicoLMS GROUP BY CursoLMSId, UniversidadId HAVING COUNT(*) > 1) x;

/* 4. Idempotencia: correr otra vez los cuatro EXEC -> todo 0 nuevos / 0 actualizados.

   5. Simular un dia sin cambios (diferencial vacio):
      DELETE FROM Temp.BrightspaceOrgUnit WHERE CuentaIntegracionLMSId = 21;
      DELETE FROM Temp.BrightspaceOrgUnitDescendiente WHERE CuentaIntegracionLMSId = 21;
      y correr los cuatro EXEC: no deben fallar ni cambiar nada (Dim y Shiny se recalculan desde Hist).

   6. Con 0 diferencias: DROP TABLE Wip.CursoAcademicoLMS_UTB_Resolucion;  (tabla del piloto) */
