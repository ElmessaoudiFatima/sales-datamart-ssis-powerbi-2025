-- Run Prepare-AgentPackage.ps1 first, then run this file with sqlcmd
-- and pass ProjectRoot as the absolute path to the repository.
USE DM_Ventes;
GO
IF SCHEMA_ID(N'ssis_stage') IS NULL
    EXEC(N'CREATE SCHEMA ssis_stage AUTHORIZATION dbo;');

IF OBJECT_ID(N'ssis_stage.Dim_Client', N'U') IS NULL
    SELECT TOP (0) ID_Client, Nom_Client, Ville, Region, Segment
    INTO ssis_stage.Dim_Client FROM dbo.Dim_Client;

IF OBJECT_ID(N'ssis_stage.Dim_Produit', N'U') IS NULL
    SELECT TOP (0) ID_Produit, Nom_Produit, Categorie, Prix_Unitaire, Cout_Unitaire
    INTO ssis_stage.Dim_Produit FROM dbo.Dim_Produit;

IF OBJECT_ID(N'ssis_stage.Fact_Ventes', N'U') IS NULL
    SELECT TOP (0) ID_Vente, Date_Vente, ID_Client, ID_Produit, Quantite, Remise
    INTO ssis_stage.Fact_Ventes FROM dbo.Fact_Ventes;
GO

USE msdb;
GO
SET XACT_ABORT ON;
BEGIN TRANSACTION;

DECLARE @job_id uniqueidentifier;
DECLARE @job_name sysname = N'Charger_DM_Ventes';
DECLARE @schedule_name sysname = N'Chargement quotidien DM_Ventes';
DECLARE @load_command nvarchar(max) =
    N'"C:\Program Files\Microsoft SQL Server\160\DTS\Binn\DTExec.exe" /FILE "$(ProjectRoot)\ETL_Ventes\ETL_Ventes\bin\Agent\Charger_DM_Ventes.dtsx" /REPORTING E';
DECLARE @publish_command nvarchar(max) = N'
SET NOCOUNT ON;
SET XACT_ABORT ON;
BEGIN TRANSACTION;

IF NOT EXISTS (SELECT 1 FROM ssis_stage.Dim_Client)
   OR NOT EXISTS (SELECT 1 FROM ssis_stage.Dim_Produit)
   OR NOT EXISTS (SELECT 1 FROM ssis_stage.Fact_Ventes)
    THROW 50001, N''Chargement interrompu : une table intermediaire est vide.'', 1;

DELETE FROM dbo.Fact_Ventes;
DELETE FROM dbo.Dim_Client;
DELETE FROM dbo.Dim_Produit;

INSERT dbo.Dim_Client (ID_Client, Nom_Client, Ville, Region, Segment)
SELECT ID_Client, Nom_Client, Ville, Region, Segment FROM ssis_stage.Dim_Client;

INSERT dbo.Dim_Produit (ID_Produit, Nom_Produit, Categorie, Prix_Unitaire, Cout_Unitaire)
SELECT ID_Produit, Nom_Produit, Categorie, Prix_Unitaire, Cout_Unitaire FROM ssis_stage.Dim_Produit;

INSERT dbo.Fact_Ventes (ID_Vente, Date_Vente, ID_Client, ID_Produit, Quantite, Remise)
SELECT ID_Vente, Date_Vente, ID_Client, ID_Produit, Quantite, Remise FROM ssis_stage.Fact_Ventes;

COMMIT TRANSACTION;

SELECT
    (SELECT COUNT(*) FROM dbo.Dim_Client) AS Clients,
    (SELECT COUNT(*) FROM dbo.Dim_Produit) AS Produits,
    (SELECT COUNT(*) FROM dbo.Fact_Ventes) AS Ventes;
';

SELECT @job_id = job_id FROM dbo.sysjobs WHERE name = @job_name;

IF @job_id IS NULL
BEGIN
    EXEC dbo.sp_add_job
        @job_name = @job_name,
        @enabled = 1,
        @description = N'Charge les classeurs avec SSIS, puis actualise DM_Ventes dans une transaction.',
        @job_id = @job_id OUTPUT;

    EXEC dbo.sp_add_jobstep
        @job_id = @job_id, @step_id = 1, @step_name = N'Extraire les sources Excel avec SSIS',
        @subsystem = N'CmdExec', @command = @load_command, @on_success_action = 3, @on_fail_action = 2;

    EXEC dbo.sp_add_jobstep
        @job_id = @job_id, @step_id = 2, @step_name = N'Actualiser le datamart et compter les lignes',
        @subsystem = N'TSQL', @database_name = N'DM_Ventes', @command = @publish_command,
        @on_success_action = 1, @on_fail_action = 2, @flags = 4;

    EXEC dbo.sp_add_jobserver @job_id = @job_id, @server_name = N'(LOCAL)';
    EXEC dbo.sp_add_jobschedule
        @job_id = @job_id, @name = @schedule_name, @enabled = 0,
        @freq_type = 4, @freq_interval = 1, @active_start_time = 80000;
END
ELSE
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM dbo.sysjobsteps
        WHERE job_id = @job_id AND step_id = 1 AND step_name = N'Extraire les sources Excel avec SSIS'
    )
        THROW 50002, N'Un autre job porte deja le nom Charger_DM_Ventes.', 1;

    EXEC dbo.sp_update_jobstep @job_id = @job_id, @step_id = 1, @command = @load_command;
    EXEC dbo.sp_update_jobstep @job_id = @job_id, @step_id = 2, @command = @publish_command;
END;

COMMIT TRANSACTION;
GO
-- After the first successful manual run, activate the daily schedule:
-- EXEC msdb.dbo.sp_update_schedule @name = N'Chargement quotidien DM_Ventes', @enabled = 1;
