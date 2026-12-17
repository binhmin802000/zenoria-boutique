# Recette PostgreSQL 17 isolée — rapport L6 (incidents d'encaissement)

Recette du SQL L6 (`sql/mp3_payment_incident_apply.sql`, `_test.sql`, `_rollback.sql`, commit `9c0236b`)
sur une reproduction fidèle de la structure de production, **avec des données fictives uniquement**.
Date : 17/12/2026. Aucune connexion à la production pendant la recette, aucune donnée cliente, aucun secret.

## 1. Environnement

| Élément | Valeur |
|---|---|
| Production | Supabase, PostgreSQL 17.11 |
| Recette | PostgreSQL 17.12-4 portable (EDB), hors dépôt, dans `$HOME/pg17-recette` (ou `ZENORIA_PG17`) |
| Écoute | `127.0.0.1:55432` uniquement, authentification SCRAM, aucun service Windows, aucun droit administrateur |
| Mot de passe | fichier `secret/pgpass.conf` du dossier de recette (accès restreint), **jamais versionné ni affiché** |
| Structure | schéma `public` de production extrait en lecture seule (éditeur SQL Supabase, `e1b-extraction.sql`), converti par `e1b-csv.ps1` ; **le fichier de structure reste hors Git** |

Le protocole PostgreSQL direct vers Supabase est bloqué par le poste (Zscaler) : la structure a été extraite par
l'éditeur SQL (HTTPS) au format CSV. Contrôle de fidélité de la méthode : rejeu dans une base vierge puis comparaison
`pg_dump` → 0 différence ; sur la structure de production : 27 tables, 90 fonctions, 64 politiques RLS, comptages identiques.

## 2. Fichiers

| Fichier | Rôle |
|---|---|
| `recette-demarrer.ps1` | Démarrage sûr : refuse si un serveur tourne déjà, si le port est pris ou si `pg_hba.conf` n'est pas strictement local ; vérifie ensuite l'écoute sur 127.0.0.1 seul |
| `e1b-extraction.sql` | Requête en **lecture seule** (`SET TRANSACTION READ ONLY`) à exécuter dans l'éditeur SQL Supabase ; ne lit que le catalogue (aucune ligne de table) |
| `e1b-csv.ps1` | Conversion du CSV exporté en SQL de structure + contrôles (29 catégories, objets attendus, recherche de motifs de secrets, empreintes SHA-256) |
| `e1c-roles-base.sql` | Rôles Supabase simulés (`anon`, `authenticated`, `service_role`, `postgres`, `supabase_admin`) et base `zenoria_recette` |
| `e1c-supabase-simule.sql` | Schémas `auth` (users, sessions, audit, `auth.uid()`/`auth.jwt()` identiques à Supabase), `storage`, `extensions` |
| `e1c-donnees-fictives.sql` | Administratrice et 2 clientes en `@recette.invalid`, 4 bijoux fictifs, 3 commandes par virement créées par la vraie fonction, IBAN `TEST-NON-UTILISABLE` |
| `e1c-scenarios-l6.sql` | E1c-2b : scénarios fonctionnels, chacun annulé (`ROLLBACK`) |
| `e1c-concurrence-l6.sh` | E1c-2c : concurrence réelle à deux sessions, sur une copie jetable `zenoria_k` supprimée à la fin |
| `e1c-gel-l6.sql` | E1c-2d : commande gelée longtemps par un incident ouvert, chaque scénario annulé |
| `resultats/` | Sorties brutes des trois dernières exécutions (données fictives) |

## 3. Reconstruction et exécution

Prérequis : dossier de recette initialisé (binaires, `data/`, `secret/pgpass.conf`), structure de production
convertie (`schema-public-reconstruit.sql`, hors Git). Dans Git Bash, depuis la racine du dépôt :

```bash
R=${ZENORIA_PG17:-$HOME/pg17-recette}
export PGPASSFILE="$(cygpath -w "$R/secret/pgpass.conf")"; unset PGPASSWORD
C="host=127.0.0.1 port=55432 user=recette_admin dbname=zenoria_recette connect_timeout=5"
powershell.exe -NoProfile -File recette/pg17/recette-demarrer.ps1
# Reconstruction (une seule fois) :
#   e1c-roles-base.sql (base postgres) ; e1c-supabase-simule.sql ; schema-public-reconstruit.sql ; e1c-donnees-fictives.sql
#   puis, paiements suspendus : sql/mp3_payment_incident_apply.sql et sql/mp3_payment_incident_test.sql
"$R/pgsql/bin/psql.exe" -X -w -v ON_ERROR_STOP=1 -d "$C" -f recette/pg17/e1c-scenarios-l6.sql
"$R/pgsql/bin/psql.exe" -X -w -v ON_ERROR_STOP=1 -d "$C" -f recette/pg17/e1c-gel-l6.sql
bash recette/pg17/e1c-concurrence-l6.sh
"$R/pgsql/bin/pg_ctl.exe" stop -D "$R/data" -m fast -w -t 60
```

Chaque ligne de résultat commence par `OK`, `KO` ou `INFO`. L'état de la base est identique avant et après.

## 4. Résultats (17/12/2026)

| Lot | Contenu | Résultat |
|---|---|---|
| E1c-2a | I1 refus si paiements non suspendus ; I2 refus si dépendance absente ; I3 installation, test `MP3_INCIDENT_CORE_OK`, refus d'une 2e installation ; N1 tests L1 à L5 identiques avant et après L6 ; X1 retour arrière sans incident → structure identique à 100 % à l'état avant L6 | ✅ |
| E1c-2b | G ouverture et refus (16 cas) ; A blocage annulation auto/cliente/admin, prolongation, confirmation normale, modification directe ; B remboursement ; R réactivation et refus stock/pièce/bijou hors ligne ; T atomicité ; C droits et confidentialité ; F montants | ✅ 79/79 |
| E1c-2c | K1 deux résolutions simultanées ; K2 résolution pendant l'annulation automatique ; K3 deux réactivations sur la même pièce unique ; K4 expédition/livraison `service_role` ; X2 retour arrière refusé avec historique | ✅ 25/25 |
| E1c-2d | Commande gelée 60 jours : réservation jamais expirée ni reprise (virement et carte), encaissement et remboursement tardifs ; 24 passages de l'annulation automatique | ✅ 23/23 |

Points de comportement constatés :

- **Facturation** (décision métier validée le 17/12/2026 : conserver) : la facture porte le **total contractuel** ;
  le remboursement intégral porte sur le **montant encaissé**. Exemples : virement de 50,00 € pour 51,90 € → facture 51,90 €,
  remboursable 50,00 € ; virement de 60,00 € pour 51,90 € → facture 51,90 €, remboursable 60,00 €. L'encaissement après incident
  accepte un écart avec la note automatique « Encaissement après incident n° X », y compris après l'échéance.
- **Concurrence** : les verrous (commande puis incident) sérialisent les résolutions ; la seconde reçoit `INCIDENT_STATE`,
  `PIECE_UNAVAILABLE` ou `INVALID_REASON`. L'annulation automatique saute sans attendre une commande verrouillée.
  Une expédition lancée pendant un encaissement ne modifie rien (l'écran répond « doit d'abord être payée ») : il suffit de relancer.
- **Commande gelée** : la réservation d'un virement n'a pas de date d'expiration ; le bijou reste réservé tant que l'incident est
  ouvert. L'annulation automatique écrit 1 avertissement par commande gelée et par passage, sans autre effet.

## 5. Limites

- Schémas privés de production non reproduits (`mp3_transfer_idem`, `mp3_cancel_backup`, `mp3_refund_backup`, `mp3_relist_backup`)
  ni tâches pg_cron : 4 tests L1 à L5 non exécutables en recette (sans lien avec L6) ; fréquence réelle de l'annulation
  automatique inconnue.
- Supabase est simulé (rôles, `auth`, `storage`) : l'API REST, Auth et le stockage réels ne sont pas testés ici ;
  la recette de l'interface se fait après déploiement, en mode Test.
- Ordre des tris et deux expressions `AND` aplaties : écarts de forme sans effet, relevés lors du contrôle de fidélité.
