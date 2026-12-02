Tu travailles avec moi sur mon projet de Business Intelligence (cours BME). **Rendu final : dimanche 6 décembre 2026 à 23h59 sur Moodle** (documentation PDF de 5 pages max + accès au code via GitHub ou ZIP), puis une présentation en direct à un enseignant. Objectif : faire avancer le projet au maximum, en autonomie, avec le moins de travail manuel possible pour moi. Le code, les noms d'objets, les commentaires et la documentation sont en anglais (projet rendu en anglais). Tu me parles en français.

## Contexte
- Machine : VM Windows 11 sur AWS, 8 Go de RAM. SQL Server 2022 (instance locale), SSMS, Visual Studio 2022 avec l'extension SSIS, Power BI Desktop, Python, Git.
- Lis d'abord ces deux fichiers, ce sont les références :
  - `docs/spec.docx` : la spécification validée par le prof.
  - `docs/homework_requirements.md` : échéances, livrables, critères attendus, retour du prof.
- Les supports de cours pertinents sont dans `docs/course/`. Appuie-toi dessus pour respecter le vocabulaire et les attentes du cours.
- Projet « Holding Pattern – Flight Delay Intelligence » : données de vols US (BTS), météo METAR horaire, aéroports et compagnies (OpenFlights), registre des avions (FAA). SQL Server en 3 couches (stage / dwh / mart). ETL en SSIS. Modèle ML de prédiction des retards > 15 min et détection d'anomalies. Reporting dans Power BI.
- Objectif de note : la note proposée (sans examen écrit). Il faut donc un système complexe : sources combinées, vraies transformations ETL, conclusions réelles tirées des données, visualisations avancées (drill-down, filtres dynamiques).

## Contraintes
- Priorité absolue : une démo qui marche de bout en bout. On enrichit ensuite.
- Planning indicatif :
  - mercredi : environnement, données, SQL ;
  - jeudi : SSIS et chargement complet ;
  - vendredi : ML et Power BI ;
  - samedi : tests et documentation ;
  - dimanche : marge et rendu.
- RAM : limite SQL Server à 3 Go (max server memory). En Python, traite les données par morceaux (chunks).
- Moins de clics possible dans Visual Studio et Power BI. Toute la logique va dans des scripts (T-SQL, Python). Les packages SSIS doivent être générés automatiquement : en Biml avec l'extension gratuite BimlExpress (explique-moi comment l'installer), sinon génère les .dtsx et vérifie qu'ils s'ouvrent dans VS.
- Un commit Git après chaque étape qui fonctionne.

## Étapes
0. Vérifie l'environnement (versions, sqlcmd/ODBC, espace disque, librairies Python) et installe ce qui manque. Présente-moi ton plan détaillé et attends mon OK. Ensuite, enchaîne sans me redemander, sauf en cas de vrai blocage.
1. Repo : arborescence `sql/`, `etl/ssis/`, `python/`, `data/raw/` (dans le .gitignore), `powerbi/`, `docs/`. Un README et un fichier de config (année, mois, liste d'aéroports). Crée aussi le CLAUDE.md (voir plus bas).
2. Téléchargement des données en Python (vérifie les URL) :
   - BTS On-Time Reporting Carrier 2024 : https://transtats.bts.gov/PREZIP/On_Time_Reporting_Carrier_On_Time_Performance_1987_present_2024_{month}.zip
   - METAR horaires de l'Iowa Environmental Mesonet pour les 30 aéroports les plus fréquentés : https://mesonet.agron.iastate.edu/cgi-bin/request/asos.py
   - OpenFlights airports.dat et airlines.dat (dépôt GitHub jpatokal/openflights)
   - Registre FAA : https://registry.faa.gov/database/ReleasableAircraft.zip
   Commence par 3 mois (MVP). Passer à 12 mois doit se faire en changeant seulement la config.
3. SQL : bases stage, dwh et mart. Tables stage. Schéma en étoile : fact_flight + dim_date, dim_time, dim_airport, dim_carrier, dim_aircraft, dim_weather, dim_delay_cause. Tables etl_audit_log et etl_error_rows. Tables mart : agrégats quotidiens par aéroport et par compagnie, ml_predictions, ml_anomalies. Scripts numérotés et ré-exécutables sans erreur.
4. Transformations en procédures stockées :
   - Nettoyage météo : conversion des unités, plafond, catégorie de vol VFR/MVFR/IFR/LIFR.
   - Dimensions en SCD type 1 (MERGE).
   - Chargement du fait : lookups des clés de substitution ; conversion heure locale → UTC avec le fuseau de l'aéroport ; rattachement de la météo à l'heure de départ et à l'heure d'arrivée ; flags delayed > 15 min, cancelled, diverted ; lignes rejetées envoyées dans etl_error_rows.
   - Agrégats du mart.
5. Packages SSIS :
   - Flight ingestion : boucle Foreach sur les fichiers mensuels, paramètres année/mois, chargement incrémental.
   - Weather, Reference dims.
   - Fact load : Data Flow avec Lookup et redirection des lignes en erreur.
   - Aggregation + ML scoring : Execute Process Task qui appelle Python.
   - Master package.
   Puis le script du job SQL Server Agent. Donne-moi les instructions exactes pour les actions manuelles qui restent dans VS.
6. ML en Python avec LightGBM :
   - Uniquement des features connues avant le départ. La météo à l'heure de départ sert de proxy de prévision : documente-le comme limite.
   - Split temporel : le dernier mois sert de jeu de test.
   - Baseline simple (régression logistique ou taux historique par route et par heure).
   - Métriques : AUC, F1, calibration. Importance des features.
   - Scores écrits dans mart.ml_predictions.
   - Détection d'anomalies : jours de perturbation anormaux par aéroport (z-score robuste ou Isolation Forest), résultats dans mart.ml_anomalies.
7. Tests : réconciliation des volumes stage → dwh. Contrôles qualité en SQL (clés manquantes, lignes orphelines, heures impossibles). Rapport de résultats dans docs/.
8. Power BI :
   - Vues SQL dédiées au reporting.
   - Fichier de mesures DAX : % à l'heure, retard moyen, taux d'annulation, etc.
   - Guide page par page (visuels, champs, slicers, drill-down et drill-through) pour les 6 questions de la spec et la page de prédiction. Je construis les visuels moi-même en suivant ce guide : il doit être très précis.
9. Rendu et présentation :
   - Documentation finale en anglais, **5 pages maximum**, qui suit la structure du template (Introduction, Main features, Technologies) : schéma d'architecture, schéma en étoile, jobs ETL, rapports, ML, tests, et les conclusions chiffrées réelles tirées des données pour chacune des 6 questions. Écris-la en Markdown puis convertis-la en PDF (pandoc ou Word). Laisse des emplacements marqués pour les captures d'écran Power BI.
   - Repo prêt à être poussé sur GitHub (README clair : installation, ordre d'exécution) et un script qui produit le ZIP du rendu (sans les données brutes).
   - Script de démo de 5 minutes pour la présentation en direct.

## CLAUDE.md
Dès l'étape 1, crée un fichier `CLAUDE.md` à la racine du repo, pour qu'une nouvelle session Claude Code reprenne le projet sans contexte. Il doit contenir :
- Le résumé du projet, l'échéance de rendu et les liens vers `docs/spec.docx` et `docs/homework_requirements.md`.
- L'environnement : VM Windows 8 Go, SQL Server 2022 (nom de l'instance, bases stage/dwh/mart), versions de Python et des outils.
- L'arborescence du repo et le rôle de chaque dossier.
- Les commandes clés : exécuter les scripts SQL dans l'ordre, télécharger les données, lancer l'ETL, entraîner et scorer le modèle, lancer les tests.
- Les conventions : nommage SQL (schémas, préfixes fact_/dim_, clés de substitution), langue du code (anglais), scripts ré-exécutables sans erreur, un commit par étape qui fonctionne.
- Les contraintes : limite de RAM, MVP sur 3 mois, priorité à une démo qui marche.
- Les décisions prises et leur raison (par exemple Biml pour SSIS, la météo comme proxy de prévision).
- Un renvoi vers `docs/PROGRESS.md` pour l'état d'avancement.
Mets-le à jour à chaque nouvelle décision ou commande importante. Garde-le court, moins de 150 lignes : le détail va dans `docs/`.

## Façon de travailler
- Autonome : pose-moi une question seulement si tu es vraiment bloqué, ou pour une action que tu ne peux pas faire toi-même (interface graphique, installation qui demande les droits admin).
- Tiens à jour `docs/PROGRESS.md` : ce qui est fait, ce qui reste, les actions manuelles à faire de mon côté.
- Si une étape prend trop de temps, simplifie et note-le dans PROGRESS.md au lieu de rester bloqué. Le rendu de dimanche passe avant tout.
