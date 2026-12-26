# Datamart des ventes · SQL Server, SSIS et Power BI

Le projet alimente `DM_Ventes` à partir de trois classeurs Excel. Le modèle Power BI utilise les clients et les produits pour analyser les ventes. La dimension SQL `Dim_Date` couvre l’année 2025.

## Automatisation du chargement

SQL Server Agent exécute le job `Charger_DM_Ventes` tous les jours à **8 h**, à l’heure locale du serveur. Cette configuration locale utilise SQL Server 2022, le moteur SSIS 64 bits (`DTExec.exe`) et le fournisseur Excel ACE présent sur le poste.

1. Le job lance une copie de déploiement du package SSIS. Elle charge `Client.xlsx`, `Produit.xlsx` et `Ventes.xlsx` dans le schéma `ssis_stage`, dans cet ordre.
2. Si SSIS réussit, le job vérifie que les trois tables intermédiaires contiennent des lignes, puis remplace le contenu de `dbo.Dim_Client`, `dbo.Dim_Produit` et `dbo.Fact_Ventes` dans une transaction. Une erreur de chargement ou de contrainte conserve les données précédentes. Le calendrier SQL est préparé séparément.

Le [package de développement](ETL_Ventes/ETL_Ventes/Charger_DM_Ventes.dtsx) sert dans Visual Studio. Le [script de préparation](ETL_Ventes/Prepare-AgentPackage.ps1) génère une copie dédiée à l’Agent dans `ETL_Ventes/ETL_Ventes/bin/Agent`, avec les chemins Excel du dépôt et le serveur indiqué.

## Installation locale

1. Sur une instance où `DM_Ventes` n’existe pas encore, exécuter [le script du datamart](sql/DM_Ventes.sql) dans SSMS. Démarrer **SQL Server Agent** avec les droits d’administration Windows.
2. Depuis la racine du dépôt sur le serveur SQL, préparer le package. Pour une instance nommée, remplacer la valeur de `-SqlServer` par `SERVEUR\INSTANCE`.

   ```powershell
   $instance = $env:COMPUTERNAME
   .\ETL_Ventes\Prepare-AgentPackage.ps1 -SqlServer $instance
   ```

3. Donner au compte qui exécute le job un accès en lecture à la copie du package et aux trois classeurs du dossier `data`. Sur une instance par défaut configurée avec le compte de service virtuel, ce compte est `NT SERVICE\SQLSERVERAGENT`. Le compte doit également pouvoir se connecter à `DM_Ventes` et écrire dans les tables intermédiaires. Si le poste utilise une autre version de SSIS ou un autre chemin d’installation, ajuster le chemin de `DTExec.exe` dans le script du job.
4. Installer le job et les tables intermédiaires avec un compte SQL autorisé à créer des jobs et des tables. Le script laisse la planification désactivée lors de la première installation.

   ```powershell
   $repo = (Get-Location).Path.Replace("'", "''")
   $script = (Get-Content -Raw -Encoding utf8 sql/job_sql_agent.sql).Replace('$(ProjectRoot)', $repo)
   $OutputEncoding = [Text.UTF8Encoding]::new($false)
   $script | sqlcmd -S $instance -E -b -f 65001
   ```

5. Lancer une première exécution dans SSMS, puis consulter **SQL Server Agent → Jobs → Charger_DM_Ventes → View History**.

   ```sql
   EXEC msdb.dbo.sp_start_job @job_name = N'Charger_DM_Ventes';
   ```

6. Après avoir confirmé la réussite des deux étapes dans l’historique, activer la planification.

   ```sql
   EXEC msdb.dbo.sp_update_schedule
       @name = N'Chargement quotidien DM_Ventes',
       @enabled = 1;
   ```

## Contrôle des résultats

Avec les classeurs fournis, le premier test doit retrouver **10 clients, 8 produits et 65 ventes**. `Dim_Date` contient **365 dates**.

```sql
USE DM_Ventes;

SELECT 'Dim_Client' AS [Table], COUNT(*) AS Lignes FROM dbo.Dim_Client
UNION ALL
SELECT 'Dim_Produit', COUNT(*) FROM dbo.Dim_Produit
UNION ALL
SELECT 'Fact_Ventes', COUNT(*) FROM dbo.Fact_Ventes
UNION ALL
SELECT 'Dim_Date', COUNT(*) FROM dbo.Dim_Date;
```

L’Agent doit être en cours d’exécution à l’heure du job. Sur un poste où son démarrage est manuel, le relancer après un redémarrage de Windows. Pour toute erreur de lecture Excel, vérifier le fournisseur ACE 64 bits et les droits du compte qui exécute le job.
