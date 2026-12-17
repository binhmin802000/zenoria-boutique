-- MP3-5c partie 2 : retour arriere (suppression de la fonction de lecture). Aucune donnee modifiee.
BEGIN;
DROP FUNCTION public.admin_relist_pending();
COMMIT;
