/* Hist.BrightspaceOrgUnitDescendiente - arbol de unidades de organizacion acumulado por cuenta.
   El dataset llega como diferencial (solo relaciones nuevas del dia), asi que la jerarquia completa
   de un curso solo se puede armar acumulando. Sin columnas de baja: si un curso se mueve de rama,
   la relacion vieja permanece (ver docs/arquitectura.md, "Limitaciones conocidas"). */
CREATE TABLE Hist.BrightspaceOrgUnitDescendiente
(
    CuentaIntegracionLMSId INT          NOT NULL,
    OrgUnitId              BIGINT       NOT NULL,   -- ancestro
    DescendantOrgUnitId    BIGINT       NOT NULL,
    CreatedOn              DATETIME2(3) NOT NULL
)
WITH (DISTRIBUTION = ROUND_ROBIN, CLUSTERED COLUMNSTORE INDEX);
