-- Zenoria E1b (option A) : extraction de la STRUCTURE du schema public depuis le catalogue PostgreSQL.
-- LECTURE SEULE : uniquement des SELECT sur le catalogue systeme. Aucune ligne des tables de l'application n'est lue.
-- Deux premieres instructions : transaction en lecture seule, et noms entierement qualifies,
-- pour cette transaction seulement (aucun reglage durable).
SET TRANSACTION READ ONLY;
SELECT pg_catalog.set_config('search_path', '', true);
WITH RECURSIVE
ext AS (SELECT classid, objid FROM pg_catalog.pg_depend WHERE deptype = 'e'),
tbl AS (
  SELECT c.oid, c.relname, c.relkind, c.relpersistence, c.reloptions, c.relowner, c.relacl, c.relrowsecurity, c.relforcerowsecurity,
         pg_catalog.format('%I.%I', 'public', c.relname) AS qn
  FROM pg_catalog.pg_class c
  WHERE c.relnamespace = 'public'::pg_catalog.regnamespace AND c.relkind IN ('r','p') AND NOT c.relispartition
    AND NOT EXISTS (SELECT 1 FROM ext WHERE ext.classid = 'pg_catalog.pg_class'::pg_catalog.regclass AND ext.objid = c.oid)
),
vw AS (
  SELECT c.oid, c.relname, c.relkind, c.reloptions, c.relowner, c.relacl, pg_catalog.format('%I.%I', 'public', c.relname) AS qn
  FROM pg_catalog.pg_class c
  WHERE c.relnamespace = 'public'::pg_catalog.regnamespace AND c.relkind IN ('v','m')
    AND NOT EXISTS (SELECT 1 FROM ext WHERE ext.classid = 'pg_catalog.pg_class'::pg_catalog.regclass AND ext.objid = c.oid)
),
sq AS (
  SELECT c.oid, c.relname, c.relowner, c.relacl, s.*, pg_catalog.format('%I.%I', 'public', c.relname) AS qn
  FROM pg_catalog.pg_class c JOIN pg_catalog.pg_sequence s ON s.seqrelid = c.oid
  WHERE c.relnamespace = 'public'::pg_catalog.regnamespace AND c.relkind = 'S'
    AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_depend d WHERE d.classid = 'pg_catalog.pg_class'::pg_catalog.regclass AND d.objid = c.oid AND d.deptype IN ('i','e'))
),
fn AS (
  SELECT p.oid, p.prokind, p.proowner, p.proacl, p.prosqlbody IS NOT NULL AS atomique, p.oid::pg_catalog.regprocedure::text AS sig
  FROM pg_catalog.pg_proc p
  WHERE p.pronamespace = 'public'::pg_catalog.regnamespace AND p.prokind IN ('f','p')
    AND NOT EXISTS (SELECT 1 FROM ext WHERE ext.classid = 'pg_catalog.pg_proc'::pg_catalog.regclass AND ext.objid = p.oid)
),
ty AS (
  SELECT t.oid, t.typname, t.typtype, t.typowner, t.typbasetype, t.typtypmod, t.typdefault, t.typnotnull, t.typrelid,
         pg_catalog.format('%I.%I', 'public', t.typname) AS qn
  FROM pg_catalog.pg_type t
  WHERE t.typnamespace = 'public'::pg_catalog.regnamespace AND t.typtype IN ('e','d','c')
    AND (t.typtype <> 'c' OR (SELECT relkind FROM pg_catalog.pg_class WHERE oid = t.typrelid) = 'c')
    AND NOT EXISTS (SELECT 1 FROM ext WHERE ext.classid = 'pg_catalog.pg_type'::pg_catalog.regclass AND ext.objid = t.oid)
),
vdep AS (
  SELECT DISTINCT r.ev_class AS v, d.refobjid AS w
  FROM pg_catalog.pg_rewrite r
  JOIN pg_catalog.pg_depend d ON d.classid = 'pg_catalog.pg_rewrite'::pg_catalog.regclass AND d.objid = r.oid
       AND d.refclassid = 'pg_catalog.pg_class'::pg_catalog.regclass AND d.refobjid <> r.ev_class
  WHERE r.ev_class IN (SELECT oid FROM vw) AND d.refobjid IN (SELECT oid FROM vw)
),
vlvl AS (
  SELECT oid AS v, 0 AS n FROM vw
  UNION ALL
  SELECT d.v, l.n + 1 FROM vlvl l JOIN vdep d ON d.w = l.v WHERE l.n < 50
),
vord AS (SELECT v, max(n) AS n FROM vlvl GROUP BY v),
acl_rel AS (
  SELECT x.qn, x.kind, x.relowner, a.grantee, a.privilege_type, a.is_grantable
  FROM (SELECT qn, 'TABLE' AS kind, relowner, relacl FROM tbl UNION ALL SELECT qn, 'TABLE', relowner, relacl FROM vw
        UNION ALL SELECT qn, 'SEQUENCE', relowner, relacl FROM sq) x
  CROSS JOIN LATERAL pg_catalog.aclexplode(x.relacl) a
  WHERE x.relacl IS NOT NULL
),
rel_acl_set AS (
  SELECT qn, 'TABLE' AS kind, relowner FROM tbl WHERE relacl IS NOT NULL UNION ALL SELECT qn, 'TABLE', relowner FROM vw WHERE relacl IS NOT NULL
  UNION ALL SELECT qn, 'SEQUENCE', relowner FROM sq WHERE relacl IS NOT NULL
),
r AS (
  -- 00 contexte
  SELECT 0 AS ordre, 'contexte' AS categorie, 1 AS nb,
         pg_catalog.format('-- version=%s ; utilisateur=%s ; search_path=[%s] ; lecture_seule=%s ; extrait_le=%s',
           pg_catalog.current_setting('server_version'), current_user, pg_catalog.current_setting('search_path'),
           pg_catalog.current_setting('transaction_read_only'), pg_catalog.now()) AS ddl
  UNION ALL
  -- 01 extensions (information ; installees separement sur la recette)
  SELECT 1, 'extensions', count(*)::int, pg_catalog.string_agg(pg_catalog.format('-- extension %s %s dans le schema %s', e.extname, e.extversion, n.nspname), E'\n' ORDER BY e.extname)
  FROM pg_catalog.pg_extension e JOIN pg_catalog.pg_namespace n ON n.oid = e.extnamespace
  UNION ALL
  SELECT 2, 'types_enum', count(*)::int, pg_catalog.string_agg(d, E'\n' ORDER BY k) FROM (
    SELECT ty.typname AS k, pg_catalog.format('CREATE TYPE %s AS ENUM (%s);', ty.qn,
      (SELECT pg_catalog.string_agg(pg_catalog.quote_literal(e.enumlabel), ', ' ORDER BY e.enumsortorder) FROM pg_catalog.pg_enum e WHERE e.enumtypid = ty.oid)) AS d
    FROM ty WHERE ty.typtype = 'e') s
  UNION ALL
  SELECT 3, 'types_domaine', count(*)::int, pg_catalog.string_agg(d, E'\n' ORDER BY k) FROM (
    SELECT ty.typname AS k, pg_catalog.format('CREATE DOMAIN %s AS %s%s%s;', ty.qn, pg_catalog.format_type(ty.typbasetype, ty.typtypmod),
      CASE WHEN ty.typdefault IS NOT NULL THEN ' DEFAULT ' || ty.typdefault ELSE '' END, CASE WHEN ty.typnotnull THEN ' NOT NULL' ELSE '' END)
      || coalesce((SELECT pg_catalog.string_agg(pg_catalog.format(E'\nALTER DOMAIN %s ADD CONSTRAINT %I %s;', ty.qn, c.conname, pg_catalog.pg_get_constraintdef(c.oid)), '' ORDER BY c.conname)
                   FROM pg_catalog.pg_constraint c WHERE c.contypid = ty.oid), '') AS d
    FROM ty WHERE ty.typtype = 'd') s
  UNION ALL
  SELECT 4, 'types_composites', count(*)::int, pg_catalog.string_agg(d, E'\n' ORDER BY k) FROM (
    SELECT ty.typname AS k, pg_catalog.format('CREATE TYPE %s AS (%s);', ty.qn,
      (SELECT pg_catalog.string_agg(pg_catalog.format('%I %s', a.attname, pg_catalog.format_type(a.atttypid, a.atttypmod)), ', ' ORDER BY a.attnum)
       FROM pg_catalog.pg_attribute a WHERE a.attrelid = ty.typrelid AND a.attnum > 0 AND NOT a.attisdropped)) AS d
    FROM ty WHERE ty.typtype = 'c') s
  UNION ALL
  SELECT 5, 'sequences', count(*)::int, pg_catalog.string_agg(pg_catalog.format('CREATE SEQUENCE %s AS %s START WITH %s INCREMENT BY %s MINVALUE %s MAXVALUE %s CACHE %s%s;',
      qn, pg_catalog.format_type(seqtypid, NULL), seqstart, seqincrement, seqmin, seqmax, seqcache, CASE WHEN seqcycle THEN ' CYCLE' ELSE '' END), E'\n' ORDER BY relname) FROM sq
  UNION ALL
  SELECT 6, 'tables', count(*)::int, pg_catalog.string_agg(d, E'\n' ORDER BY k) FROM (
    SELECT tbl.relname AS k, pg_catalog.format(E'CREATE %sTABLE %s (\n    %s\n)%s%s;', CASE WHEN tbl.relpersistence = 'u' THEN 'UNLOGGED ' ELSE '' END, tbl.qn,
      coalesce((SELECT pg_catalog.string_agg(pg_catalog.format('%I %s%s%s%s%s', a.attname, pg_catalog.format_type(a.atttypid, a.atttypmod),
          CASE WHEN a.attcollation <> 0 AND a.attcollation <> t.typcollation THEN ' COLLATE ' || a.attcollation::pg_catalog.regcollation::text ELSE '' END,
          CASE a.attidentity WHEN 'a' THEN ' GENERATED ALWAYS AS IDENTITY' WHEN 'd' THEN ' GENERATED BY DEFAULT AS IDENTITY' ELSE '' END,
          CASE WHEN a.attgenerated = 's' THEN ' GENERATED ALWAYS AS (' || pg_catalog.pg_get_expr(ad.adbin, ad.adrelid) || ') STORED' ELSE '' END,
          CASE WHEN a.attnotnull THEN ' NOT NULL' ELSE '' END), E',\n    ' ORDER BY a.attnum)
        FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_type t ON t.oid = a.atttypid
        LEFT JOIN pg_catalog.pg_attrdef ad ON ad.adrelid = a.attrelid AND ad.adnum = a.attnum
        WHERE a.attrelid = tbl.oid AND a.attnum > 0 AND NOT a.attisdropped), ''),
      CASE WHEN tbl.relkind = 'p' THEN ' PARTITION BY ' || pg_catalog.pg_get_partkeydef(tbl.oid) ELSE '' END,
      CASE WHEN tbl.reloptions IS NOT NULL THEN ' WITH (' || pg_catalog.array_to_string(tbl.reloptions, ', ') || ')' ELSE '' END) AS d
    FROM tbl) s
  UNION ALL
  SELECT 7, 'fonctions', count(*)::int, pg_catalog.string_agg(pg_catalog.rtrim(pg_catalog.pg_get_functiondef(oid), E'\n') || ';', E'\n\n' ORDER BY sig, oid) FROM fn WHERE NOT atomique
  UNION ALL
  SELECT 8, 'valeurs_par_defaut', count(*)::int, pg_catalog.string_agg(pg_catalog.format('ALTER TABLE ONLY %s ALTER COLUMN %I SET DEFAULT %s;', tbl.qn, a.attname, pg_catalog.pg_get_expr(ad.adbin, ad.adrelid)), E'\n' ORDER BY tbl.relname, a.attnum)
  FROM tbl JOIN pg_catalog.pg_attribute a ON a.attrelid = tbl.oid AND a.attnum > 0 AND NOT a.attisdropped AND a.attgenerated = ''
  JOIN pg_catalog.pg_attrdef ad ON ad.adrelid = a.attrelid AND ad.adnum = a.attnum
  UNION ALL
  SELECT 9, 'vues', count(*)::int, pg_catalog.string_agg(
      CASE WHEN vw.relkind = 'm'
        THEN pg_catalog.format(E'CREATE MATERIALIZED VIEW %s%s AS\n%s\nWITH NO DATA;', vw.qn, CASE WHEN vw.reloptions IS NOT NULL THEN ' WITH (' || pg_catalog.array_to_string(vw.reloptions, ', ') || ')' ELSE '' END, pg_catalog.regexp_replace(pg_catalog.pg_get_viewdef(vw.oid), ';\s*$', ''))
        ELSE pg_catalog.format(E'CREATE VIEW %s%s AS\n%s;', vw.qn, CASE WHEN vw.reloptions IS NOT NULL THEN ' WITH (' || pg_catalog.array_to_string(vw.reloptions, ', ') || ')' ELSE '' END, pg_catalog.regexp_replace(pg_catalog.pg_get_viewdef(vw.oid), ';\s*$', ''))
      END, E'\n\n' ORDER BY vord.n, vw.relname)
  FROM vw JOIN vord ON vord.v = vw.oid
  UNION ALL
  SELECT 10, 'fonctions_atomiques', count(*)::int, pg_catalog.string_agg(pg_catalog.rtrim(pg_catalog.pg_get_functiondef(oid), E'\n') || ';', E'\n\n' ORDER BY sig, oid) FROM fn WHERE atomique
  UNION ALL
  SELECT 11, 'sequences_rattachement', count(*)::int, pg_catalog.string_agg(pg_catalog.format('ALTER SEQUENCE %s OWNED BY %s.%I;', sq.qn, tbl.qn, a.attname), E'\n' ORDER BY sq.relname)
  FROM sq JOIN pg_catalog.pg_depend d ON d.classid = 'pg_catalog.pg_class'::pg_catalog.regclass AND d.objid = sq.oid AND d.deptype = 'a' AND d.refclassid = 'pg_catalog.pg_class'::pg_catalog.regclass
  JOIN tbl ON tbl.oid = d.refobjid JOIN pg_catalog.pg_attribute a ON a.attrelid = d.refobjid AND a.attnum = d.refobjsubid
  UNION ALL
  SELECT 12, 'contraintes_cles', count(*)::int, pg_catalog.string_agg(pg_catalog.format('ALTER TABLE ONLY %s ADD CONSTRAINT %I %s;', tbl.qn, c.conname, pg_catalog.pg_get_constraintdef(c.oid)), E'\n' ORDER BY tbl.relname, c.conname)
  FROM pg_catalog.pg_constraint c JOIN tbl ON tbl.oid = c.conrelid WHERE c.contype IN ('p','u','x') AND c.conislocal
  UNION ALL
  SELECT 13, 'contraintes_check', count(*)::int, pg_catalog.string_agg(pg_catalog.format('ALTER TABLE ONLY %s ADD CONSTRAINT %I %s;', tbl.qn, c.conname, pg_catalog.pg_get_constraintdef(c.oid)), E'\n' ORDER BY tbl.relname, c.conname)
  FROM pg_catalog.pg_constraint c JOIN tbl ON tbl.oid = c.conrelid WHERE c.contype = 'c' AND c.conislocal
  UNION ALL
  SELECT 14, 'contraintes_etrangeres', count(*)::int, pg_catalog.string_agg(pg_catalog.format('ALTER TABLE ONLY %s ADD CONSTRAINT %I %s;', tbl.qn, c.conname, pg_catalog.pg_get_constraintdef(c.oid)), E'\n' ORDER BY tbl.relname, c.conname)
  FROM pg_catalog.pg_constraint c JOIN tbl ON tbl.oid = c.conrelid WHERE c.contype = 'f' AND c.conislocal
  UNION ALL
  SELECT 15, 'index', count(*)::int, pg_catalog.string_agg(pg_catalog.pg_get_indexdef(i.indexrelid) || ';', E'\n' ORDER BY ic.relname)
  FROM pg_catalog.pg_index i JOIN pg_catalog.pg_class ic ON ic.oid = i.indexrelid
  WHERE i.indrelid IN (SELECT oid FROM tbl UNION ALL SELECT oid FROM vw WHERE relkind = 'm')
    AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_constraint c WHERE c.conindid = i.indexrelid AND c.conrelid = i.indrelid AND c.contype IN ('p','u','x'))
  UNION ALL
  SELECT 16, 'declencheurs', count(*)::int, pg_catalog.string_agg(pg_catalog.pg_get_triggerdef(tg.oid) || ';'
      || CASE tg.tgenabled WHEN 'D' THEN pg_catalog.format(E'\nALTER TABLE %s DISABLE TRIGGER %I;', tbl.qn, tg.tgname)
                           WHEN 'R' THEN pg_catalog.format(E'\nALTER TABLE %s ENABLE REPLICA TRIGGER %I;', tbl.qn, tg.tgname)
                           WHEN 'A' THEN pg_catalog.format(E'\nALTER TABLE %s ENABLE ALWAYS TRIGGER %I;', tbl.qn, tg.tgname) ELSE '' END, E'\n' ORDER BY tbl.relname, tg.tgname)
  FROM pg_catalog.pg_trigger tg JOIN tbl ON tbl.oid = tg.tgrelid WHERE NOT tg.tgisinternal
  UNION ALL
  SELECT 17, 'rls', count(*)::int, pg_catalog.string_agg(pg_catalog.format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY;', qn) || CASE WHEN relforcerowsecurity THEN pg_catalog.format(E'\nALTER TABLE %s FORCE ROW LEVEL SECURITY;', qn) ELSE '' END, E'\n' ORDER BY relname)
  FROM tbl WHERE relrowsecurity
  UNION ALL
  SELECT 18, 'politiques_rls', count(*)::int, pg_catalog.string_agg(pg_catalog.format('CREATE POLICY %I ON %s AS %s FOR %s TO %s%s%s;', p.polname, tbl.qn,
      CASE WHEN p.polpermissive THEN 'PERMISSIVE' ELSE 'RESTRICTIVE' END,
      CASE p.polcmd WHEN 'r' THEN 'SELECT' WHEN 'a' THEN 'INSERT' WHEN 'w' THEN 'UPDATE' WHEN 'd' THEN 'DELETE' ELSE 'ALL' END,
      (SELECT pg_catalog.string_agg(CASE WHEN ro = 0 THEN 'PUBLIC' ELSE pg_catalog.quote_ident(pg_catalog.pg_get_userbyid(ro)) END, ', ' ORDER BY ro) FROM pg_catalog.unnest(p.polroles) ro),
      CASE WHEN p.polqual IS NOT NULL THEN ' USING (' || pg_catalog.pg_get_expr(p.polqual, p.polrelid) || ')' ELSE '' END,
      CASE WHEN p.polwithcheck IS NOT NULL THEN ' WITH CHECK (' || pg_catalog.pg_get_expr(p.polwithcheck, p.polrelid) || ')' ELSE '' END), E'\n' ORDER BY tbl.relname, p.polname)
  FROM pg_catalog.pg_policy p JOIN tbl ON tbl.oid = p.polrelid
  UNION ALL
  SELECT 19, 'proprietaires', count(*)::int, pg_catalog.string_agg(d, E'\n' ORDER BY k) FROM (
    SELECT '1' || relname AS k, pg_catalog.format('ALTER TABLE %s OWNER TO %I;', qn, pg_catalog.pg_get_userbyid(relowner)) AS d FROM tbl
    UNION ALL SELECT '2' || relname, pg_catalog.format('ALTER %s %s OWNER TO %I;', CASE relkind WHEN 'm' THEN 'MATERIALIZED VIEW' ELSE 'VIEW' END, qn, pg_catalog.pg_get_userbyid(relowner)) FROM vw
    UNION ALL SELECT '3' || relname, pg_catalog.format('ALTER SEQUENCE %s OWNER TO %I;', qn, pg_catalog.pg_get_userbyid(relowner)) FROM sq
    UNION ALL SELECT '4' || sig, pg_catalog.format('ALTER %s %s OWNER TO %I;', CASE prokind WHEN 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END, sig, pg_catalog.pg_get_userbyid(proowner)) FROM fn
    UNION ALL SELECT '5' || typname, pg_catalog.format('ALTER %s %s OWNER TO %I;', CASE typtype WHEN 'd' THEN 'DOMAIN' ELSE 'TYPE' END, qn, pg_catalog.pg_get_userbyid(typowner)) FROM ty
  ) s
  UNION ALL
  SELECT 20, 'droits', count(*)::int, pg_catalog.string_agg(d, E'\n' ORDER BY k) FROM (
    -- schema public
    SELECT '0a' AS k, 'REVOKE ALL ON SCHEMA public FROM PUBLIC;' AS d
    FROM pg_catalog.pg_namespace WHERE nspname = 'public' AND nspacl IS NOT NULL
    UNION ALL
    SELECT '0b' || CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.pg_get_userbyid(a.grantee) END || a.privilege_type,
      pg_catalog.format('GRANT %s ON SCHEMA public TO %s%s;', a.privilege_type, CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.quote_ident(pg_catalog.pg_get_userbyid(a.grantee)) END, CASE WHEN a.is_grantable THEN ' WITH GRANT OPTION' ELSE '' END)
    FROM pg_catalog.pg_namespace n CROSS JOIN LATERAL pg_catalog.aclexplode(n.nspacl) a WHERE n.nspname = 'public'
    UNION ALL
    -- tables, vues, sequences
    SELECT '1' || qn || '0', pg_catalog.format('REVOKE ALL ON %s %s FROM PUBLIC;', kind, qn) || pg_catalog.format(E'\nREVOKE ALL ON %s %s FROM %I;', kind, qn, pg_catalog.pg_get_userbyid(relowner)) FROM rel_acl_set
    UNION ALL
    SELECT '1' || qn || '1' || CASE WHEN grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.pg_get_userbyid(grantee) END || privilege_type,
      pg_catalog.format('GRANT %s ON %s %s TO %s%s;', privilege_type, kind, qn, CASE WHEN grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.quote_ident(pg_catalog.pg_get_userbyid(grantee)) END, CASE WHEN is_grantable THEN ' WITH GRANT OPTION' ELSE '' END)
    FROM acl_rel
    UNION ALL
    -- colonnes
    SELECT '2' || tbl.qn || a.attname || CASE WHEN x.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.pg_get_userbyid(x.grantee) END || x.privilege_type,
      pg_catalog.format('GRANT %s (%I) ON TABLE %s TO %s%s;', x.privilege_type, a.attname, tbl.qn, CASE WHEN x.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.quote_ident(pg_catalog.pg_get_userbyid(x.grantee)) END, CASE WHEN x.is_grantable THEN ' WITH GRANT OPTION' ELSE '' END)
    FROM tbl JOIN pg_catalog.pg_attribute a ON a.attrelid = tbl.oid AND a.attnum > 0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
    CROSS JOIN LATERAL pg_catalog.aclexplode(a.attacl) x
    UNION ALL
    -- fonctions et procedures
    SELECT '3' || sig || '0', pg_catalog.format('REVOKE ALL ON %s %s FROM PUBLIC;', CASE prokind WHEN 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END, sig) || pg_catalog.format(E'\nREVOKE ALL ON %s %s FROM %I;', CASE prokind WHEN 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END, sig, pg_catalog.pg_get_userbyid(proowner))
    FROM fn WHERE proacl IS NOT NULL
    UNION ALL
    SELECT '3' || fn.sig || '1' || CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.pg_get_userbyid(a.grantee) END,
      pg_catalog.format('GRANT %s ON %s %s TO %s%s;', a.privilege_type, CASE fn.prokind WHEN 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END, fn.sig, CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.quote_ident(pg_catalog.pg_get_userbyid(a.grantee)) END, CASE WHEN a.is_grantable THEN ' WITH GRANT OPTION' ELSE '' END)
    FROM fn CROSS JOIN LATERAL pg_catalog.aclexplode(fn.proacl) a WHERE fn.proacl IS NOT NULL
  ) s
  UNION ALL
  SELECT 21, 'droits_par_defaut', count(*)::int, pg_catalog.string_agg(pg_catalog.format('ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA public GRANT %s ON %s TO %s%s;',
      pg_catalog.pg_get_userbyid(d.defaclrole), a.privilege_type,
      CASE d.defaclobjtype WHEN 'r' THEN 'TABLES' WHEN 'S' THEN 'SEQUENCES' WHEN 'f' THEN 'FUNCTIONS' WHEN 'T' THEN 'TYPES' ELSE 'SCHEMAS' END,
      CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.quote_ident(pg_catalog.pg_get_userbyid(a.grantee)) END, CASE WHEN a.is_grantable THEN ' WITH GRANT OPTION' ELSE '' END),
      E'\n' ORDER BY pg_catalog.pg_get_userbyid(d.defaclrole), d.defaclobjtype, a.grantee, a.privilege_type)
  FROM pg_catalog.pg_default_acl d CROSS JOIN LATERAL pg_catalog.aclexplode(d.defaclacl) a
  WHERE d.defaclnamespace = 'public'::pg_catalog.regnamespace
  UNION ALL
  SELECT 22, 'commentaires', count(*)::int, pg_catalog.string_agg(d, E'\n' ORDER BY k) FROM (
    SELECT '0' AS k, pg_catalog.format('COMMENT ON SCHEMA public IS %L;', pg_catalog.obj_description('public'::pg_catalog.regnamespace, 'pg_namespace')) AS d
    WHERE pg_catalog.obj_description('public'::pg_catalog.regnamespace, 'pg_namespace') IS NOT NULL
    UNION ALL SELECT '1' || relname, pg_catalog.format('COMMENT ON TABLE %s IS %L;', qn, pg_catalog.obj_description(oid, 'pg_class')) FROM tbl WHERE pg_catalog.obj_description(oid, 'pg_class') IS NOT NULL
    UNION ALL SELECT '2' || relname, pg_catalog.format('COMMENT ON %s %s IS %L;', CASE relkind WHEN 'm' THEN 'MATERIALIZED VIEW' ELSE 'VIEW' END, qn, pg_catalog.obj_description(oid, 'pg_class')) FROM vw WHERE pg_catalog.obj_description(oid, 'pg_class') IS NOT NULL
    UNION ALL SELECT '3' || x.relname || a.attname, pg_catalog.format('COMMENT ON COLUMN %s.%I IS %L;', x.qn, a.attname, pg_catalog.col_description(x.oid, a.attnum))
      FROM (SELECT oid, relname, qn FROM tbl UNION ALL SELECT oid, relname, qn FROM vw) x JOIN pg_catalog.pg_attribute a ON a.attrelid = x.oid AND a.attnum > 0 AND NOT a.attisdropped
      WHERE pg_catalog.col_description(x.oid, a.attnum) IS NOT NULL
    UNION ALL SELECT '4' || sig, pg_catalog.format('COMMENT ON %s %s IS %L;', CASE prokind WHEN 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END, sig, pg_catalog.obj_description(oid, 'pg_proc')) FROM fn WHERE pg_catalog.obj_description(oid, 'pg_proc') IS NOT NULL
    UNION ALL SELECT '5' || typname, pg_catalog.format('COMMENT ON %s %s IS %L;', CASE typtype WHEN 'd' THEN 'DOMAIN' ELSE 'TYPE' END, qn, pg_catalog.obj_description(oid, 'pg_type')) FROM ty WHERE pg_catalog.obj_description(oid, 'pg_type') IS NOT NULL
  ) s
  UNION ALL
  -- 30 et suivants : informations, non rejouees
  SELECT 30, 'info_declencheurs_hors_public', count(*)::int, pg_catalog.string_agg('-- ' || pg_catalog.pg_get_triggerdef(tg.oid), E'\n' ORDER BY tg.tgname)
  FROM pg_catalog.pg_trigger tg JOIN pg_catalog.pg_class c ON c.oid = tg.tgrelid JOIN pg_catalog.pg_proc p ON p.oid = tg.tgfoid
  WHERE NOT tg.tgisinternal AND c.relnamespace <> 'public'::pg_catalog.regnamespace AND p.pronamespace = 'public'::pg_catalog.regnamespace
  UNION ALL
  SELECT 31, 'info_auth_users_colonnes', count(*)::int, pg_catalog.string_agg(pg_catalog.format('-- %s %s%s', a.attname, pg_catalog.format_type(a.atttypid, a.atttypmod), CASE WHEN a.attnotnull THEN ' NOT NULL' ELSE '' END), E'\n' ORDER BY a.attnum)
  FROM pg_catalog.pg_attribute a WHERE a.attrelid = pg_catalog.to_regclass('auth.users') AND a.attnum > 0 AND NOT a.attisdropped
  UNION ALL
  SELECT 32, 'info_fonctions_auth', count(*)::int, pg_catalog.string_agg(pg_catalog.rtrim(pg_catalog.pg_get_functiondef(p.oid), E'\n') || ';', E'\n\n' ORDER BY p.proname)
  FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'auth' AND p.proname IN ('uid','jwt','role','email')
  UNION ALL
  SELECT 33, 'info_publications', count(*)::int, pg_catalog.string_agg(pg_catalog.format('-- publication %s : %s.%s', pubname, schemaname, tablename), E'\n' ORDER BY pubname, tablename)
  FROM pg_catalog.pg_publication_tables WHERE schemaname = 'public'
  UNION ALL
  SELECT 34, 'info_roles', count(*)::int, pg_catalog.string_agg(pg_catalog.format('-- role %s ; connexion=%s ; bypassrls=%s', rolname, rolcanlogin, rolbypassrls), E'\n' ORDER BY rolname)
  FROM pg_catalog.pg_roles WHERE rolname !~ '^pg_'
  UNION ALL
  SELECT 35, 'info_non_traites', 0, pg_catalog.format('-- agregats=%s ; partitions=%s ; heritages=%s ; regles=%s ; tables_etrangeres=%s ; types_intervalle=%s ; operateurs=%s ; statistiques=%s',
    (SELECT count(*) FROM pg_catalog.pg_proc p WHERE p.pronamespace = 'public'::pg_catalog.regnamespace AND p.prokind IN ('a','w') AND NOT EXISTS (SELECT 1 FROM ext WHERE ext.objid = p.oid)),
    (SELECT count(*) FROM pg_catalog.pg_class c WHERE c.relnamespace = 'public'::pg_catalog.regnamespace AND c.relispartition),
    (SELECT count(*) FROM pg_catalog.pg_inherits i WHERE i.inhrelid IN (SELECT oid FROM tbl)),
    (SELECT count(*) FROM pg_catalog.pg_rewrite rw WHERE rw.ev_class IN (SELECT oid FROM tbl) AND rw.rulename <> '_RETURN'),
    (SELECT count(*) FROM pg_catalog.pg_class c WHERE c.relnamespace = 'public'::pg_catalog.regnamespace AND c.relkind = 'f'),
    (SELECT count(*) FROM pg_catalog.pg_type t WHERE t.typnamespace = 'public'::pg_catalog.regnamespace AND t.typtype IN ('r','m') AND NOT EXISTS (SELECT 1 FROM ext WHERE ext.objid = t.oid)),
    (SELECT count(*) FROM pg_catalog.pg_operator o WHERE o.oprnamespace = 'public'::pg_catalog.regnamespace AND NOT EXISTS (SELECT 1 FROM ext WHERE ext.objid = o.oid)),
    (SELECT count(*) FROM pg_catalog.pg_statistic_ext s WHERE s.stxnamespace = 'public'::pg_catalog.regnamespace))
)
SELECT ordre, categorie, nb, coalesce(ddl, '') AS ddl FROM r ORDER BY ordre;
