-- SQL Server 2022+ / Fabric Warehouse.
-- Removes the 72 shipped test procedures, framework objects and legacy API names.
-- Preserves schemas, unrelated user objects, tables and data.
-- Custom tests that depend on the framework will need it reinstalled.
-- Run the entire file outside a transaction. Cleanup is not atomic.
IF @@TRANCOUNT > 0
BEGIN
	IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
		RAISERROR(N'Run uninstall.sql outside a transaction.', 16, 1);
	ELSE
		EXEC sys.sp_executesql N'SET XACT_ABORT OFF; RAISERROR(N''Run uninstall.sql outside a transaction.'', 16, 1);';
	RETURN;
END;
EXEC sys.sp_executesql N'IF CAST(SERVERPROPERTY(''EngineEdition'') AS int) <> 11
BEGIN
	EXEC sys.sp_executesql N''IF (@@OPTIONS & 2) = 2
	BEGIN
		SET XACT_ABORT OFF;
		RAISERROR(N''''Run uninstall.sql with IMPLICIT_TRANSACTIONS OFF.'''',16,1);
	END;'' ;
	DECLARE @implicit_guard bit;
	EXEC sys.sp_executesql N''SELECT @enabled=IIF((@@OPTIONS & 2)=2,1,0);'',
		N''@enabled bit OUTPUT'', @enabled=@implicit_guard OUTPUT;
	IF @implicit_guard=1 RETURN;
END;
SET NOCOUNT ON;

BEGIN TRY
	EXEC sys.sp_executesql N''DECLARE @stale_id int, @stale_name nvarchar(517), @cleanup_sql nvarchar(max);
	WHILE 1 = 1
	BEGIN
		SET @stale_id = NULL;
		SELECT TOP (1) @stale_id = p.object_id,
			@stale_name = QUOTENAME(OBJECT_SCHEMA_NAME(p.object_id)) + N''''.'''' + QUOTENAME(p.name)
		FROM sys.procedures p JOIN sys.sql_modules m ON m.object_id = p.object_id
		WHERE p.schema_id = SCHEMA_ID(N''''tests'''') AND DATALENGTH(p.name) = 100
			AND p.name COLLATE Latin1_General_100_BIN2 LIKE
				N''''replicate@install[_]'''' + REPLICATE(N''''[0-9A-Fa-f]'''', 32)
			AND CHARINDEX(N''''T-TEST installer-owned verification wrapper v1'''',
				m.definition COLLATE Latin1_General_100_BIN2) > 0;
		IF @stale_id IS NULL BREAK;
		IF OBJECT_ID(N''''test.test_vectors'''', N''''U'''') IS NOT NULL
			DELETE test.test_vectors WHERE DATALENGTH(CONVERT(nvarchar(max), procedure_name)) = DATALENGTH(@stale_name)
				AND CONVERT(varbinary(max), CONVERT(nvarchar(max), procedure_name)) = CONVERT(varbinary(max), @stale_name);
		IF OBJECT_ID(N''''test.test_dimension_values'''', N''''U'''') IS NOT NULL
			DELETE test.test_dimension_values WHERE DATALENGTH(CONVERT(nvarchar(max), procedure_name)) = DATALENGTH(@stale_name)
				AND CONVERT(varbinary(max), CONVERT(nvarchar(max), procedure_name)) = CONVERT(varbinary(max), @stale_name);
		SET @cleanup_sql = N''''DROP PROCEDURE '''' + @stale_name;
		EXEC sys.sp_executesql @cleanup_sql;
	END;'';
	-- Basic verification (17).
	DROP PROCEDURE IF EXISTS [tests].[test.test];
	DROP PROCEDURE IF EXISTS [tests].[test.test@name_convention];
	DROP PROCEDURE IF EXISTS [tests].[test.format_message];
	DROP PROCEDURE IF EXISTS [tests].[test.throw];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_equals];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_float_equals];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_resultset_equals];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_schema_equals];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_query_schemas_equal];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_query_equals];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_error];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_not_null];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_null];
	DROP PROCEDURE IF EXISTS [tests].[test.is_equal];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@tables];
	DROP PROCEDURE IF EXISTS [tests].[stdev@basic];
	DROP PROCEDURE IF EXISTS [tests].[data_types@basic];
	DROP PROCEDURE IF EXISTS [tests].[power@vectors];
	DROP PROCEDURE IF EXISTS [tests].[replicate@dimensions];

	-- Additional framework coverage (16).
	DROP PROCEDURE IF EXISTS [tests].[test.is_equal@fc_values];
	DROP PROCEDURE IF EXISTS [tests].[test.is_json_equal@fc_json];
	DROP PROCEDURE IF EXISTS [tests].[test.is_equal_openjson@fc_json];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_equals@fc_assertions];
	DROP PROCEDURE IF EXISTS [tests].[test.throw_error@fc_error_helpers];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_null@fc_null];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_not_null@fc_not_null];
	DROP PROCEDURE IF EXISTS [tests].[test.fail@fc_failure];
	DROP PROCEDURE IF EXISTS [tests].[test._fail@fc_failure];
	DROP PROCEDURE IF EXISTS [tests].[test.fail_no_error@fc_no_error];
	DROP PROCEDURE IF EXISTS [tests].[test.fail@fc_no_error];
	DROP PROCEDURE IF EXISTS [tests].[test.error@fc_no_error];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_error_like@fc_patterns];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_error_number@fc_error_assertions];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_error@fc_patterns];
	DROP PROCEDURE IF EXISTS [tests].[test.assert_error@fc_error_assertions];
	DROP PROCEDURE IF EXISTS [tests].[test.format_message@fc_parameters];
	DROP PROCEDURE IF EXISTS [tests].[test.log@fc_logging];
	DROP PROCEDURE IF EXISTS [tests].[test.throw@fc_throwing];
	DROP PROCEDURE IF EXISTS [tests].[test.test@fc_catalog];
	DROP PROCEDURE IF EXISTS [tests].[test.set_registration_scope@fc_context];
	DROP PROCEDURE IF EXISTS [tests].[test.set_scope@fc_context];
	DROP PROCEDURE IF EXISTS [tests].[test.vector@fc_literals];
	DROP PROCEDURE IF EXISTS [tests].[test.normalize_json@fc_normalization];
	DROP PROCEDURE IF EXISTS [tests].[test.normalize_json@fc_numbers];
	DROP PROCEDURE IF EXISTS [tests].[test.normalize_number@fc_numbers];

	-- Additional catalog comparisons (12).
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@views];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@procedures];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@key_constraints];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@foreign_keys];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@check_constraints];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@default_constraints];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@information_schema.tables];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@information_schema.views];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@information_schema.routines];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@information_schema.table_constraints];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@information_schema.check_constraints];
	DROP PROCEDURE IF EXISTS [tests].[sys.objects@information_schema.referential_constraints];

	-- Additional STDEV cases (27).
	DROP PROCEDURE IF EXISTS [tests].[stdev@log_0];
	DROP PROCEDURE IF EXISTS [tests].[stdev@sin_0];
	DROP PROCEDURE IF EXISTS [tests].[stdev@value_0];
	DROP PROCEDURE IF EXISTS [tests].[stdev@log_1];
	DROP PROCEDURE IF EXISTS [tests].[stdev@sin_1];
	DROP PROCEDURE IF EXISTS [tests].[stdev@value_1];
	DROP PROCEDURE IF EXISTS [tests].[stdev@log_2];
	DROP PROCEDURE IF EXISTS [tests].[stdev@sin_2];
	DROP PROCEDURE IF EXISTS [tests].[stdev@value_2];
	DROP PROCEDURE IF EXISTS [tests].[stdev@log_3];
	DROP PROCEDURE IF EXISTS [tests].[stdev@sin_3];
	DROP PROCEDURE IF EXISTS [tests].[stdev@value_3];
	DROP PROCEDURE IF EXISTS [tests].[stdev@log_10];
	DROP PROCEDURE IF EXISTS [tests].[stdev@sin_10];
	DROP PROCEDURE IF EXISTS [tests].[stdev@value_10];
	DROP PROCEDURE IF EXISTS [tests].[stdev@log_100];
	DROP PROCEDURE IF EXISTS [tests].[stdev@sin_100];
	DROP PROCEDURE IF EXISTS [tests].[stdev@value_100];
	DROP PROCEDURE IF EXISTS [tests].[stdev@log_1000];
	DROP PROCEDURE IF EXISTS [tests].[stdev@sin_1000];
	DROP PROCEDURE IF EXISTS [tests].[stdev@value_1000];
	DROP PROCEDURE IF EXISTS [tests].[stdev@log_10000];
	DROP PROCEDURE IF EXISTS [tests].[stdev@sin_10000];
	DROP PROCEDURE IF EXISTS [tests].[stdev@value_10000];
	DROP PROCEDURE IF EXISTS [tests].[stdev@log_100000];
	DROP PROCEDURE IF EXISTS [tests].[stdev@sin_100000];
	DROP PROCEDURE IF EXISTS [tests].[stdev@value_100000];

	DROP PROCEDURE IF EXISTS [test].[run];
	DROP PROCEDURE IF EXISTS [test].[clear_registrations];
	DROP PROCEDURE IF EXISTS [test].[clear_all_registrations];
	DROP PROCEDURE IF EXISTS [test].[reset];
	DROP PROCEDURE IF EXISTS [test].[vector];
	DROP PROCEDURE IF EXISTS [test].[dimension];
	DROP PROCEDURE IF EXISTS [test].[set_registration_scope];
	DROP PROCEDURE IF EXISTS [test].[set_scope];
	DROP PROCEDURE IF EXISTS [test].[assert_resultset_equals];
	DROP PROCEDURE IF EXISTS [test].[assert_schema_equals];
	DROP PROCEDURE IF EXISTS [test].[assert_signature];
	DROP PROCEDURE IF EXISTS [test].[assert_schema_signature];
	DROP PROCEDURE IF EXISTS [test].[assert_query_schemas_equal];
	DROP PROCEDURE IF EXISTS [test].[assert_schema];
	DROP PROCEDURE IF EXISTS [test].[get_query_schema];
	DROP PROCEDURE IF EXISTS [test].[assert_not_equals];
	DROP PROCEDURE IF EXISTS [test].[assert_like];
	DROP PROCEDURE IF EXISTS [test].[assert_object_exists];
	DROP PROCEDURE IF EXISTS [test].[assert_object_does_not_exist];
	DROP PROCEDURE IF EXISTS [test].[assert_empty_table];
	DROP PROCEDURE IF EXISTS [test].[assert_equals_table];
	DROP PROCEDURE IF EXISTS [test].[get_table_info];
	DROP PROCEDURE IF EXISTS [test].[assert_query_equals];
	IF OBJECT_ID(N''[test].[assert_equals]'', N''P'') IS NOT NULL
		DROP PROCEDURE [test].[assert_equals];
	IF OBJECT_ID(N''[test].[assert_float_equals]'', N''P'') IS NOT NULL
		DROP PROCEDURE [test].[assert_float_equals];
	IF OBJECT_ID(N''[test].[assert_null]'', N''P'') IS NOT NULL
		DROP PROCEDURE [test].[assert_null];
	IF OBJECT_ID(N''[test].[assert_not_null]'', N''P'') IS NOT NULL
		DROP PROCEDURE [test].[assert_not_null];
	IF OBJECT_ID(N''[test].[assert_error]'', N''P'') IS NOT NULL
		DROP PROCEDURE [test].[assert_error];
	IF OBJECT_ID(N''[test].[fail_no_error]'', N''P'') IS NOT NULL
		DROP PROCEDURE [test].[fail_no_error];
	IF OBJECT_ID(N''[test].[fail]'', N''P'') IS NOT NULL
		DROP PROCEDURE [test].[fail];
	DROP PROCEDURE IF EXISTS [test].[throw];
	DROP PROCEDURE IF EXISTS [test].[log];
	IF OBJECT_ID(N''[test].[test]'', N''V'') IS NOT NULL
		DROP VIEW [test].[test];
	IF OBJECT_ID(N''[test].[test_procedures]'', N''V'') IS NOT NULL
		DROP VIEW [test].[test_procedures];

	IF OBJECT_ID(N''[test].[assert_equals]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[assert_equals];
	IF OBJECT_ID(N''[test].[assert_float_equals]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[assert_float_equals];
	IF OBJECT_ID(N''[test].[assert_null]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[assert_null];
	IF OBJECT_ID(N''[test].[assert_not_null]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[assert_not_null];
	IF OBJECT_ID(N''[test].[assert_error_like]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[assert_error_like];
	IF OBJECT_ID(N''[test].[assert_error]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[assert_error];
	IF OBJECT_ID(N''[test].[assert_error_number]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[assert_error_number];
	IF OBJECT_ID(N''[test].[error]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[error];
	IF OBJECT_ID(N''[test].[fail_no_error]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[fail_no_error];
	IF OBJECT_ID(N''[test].[fail]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[fail];
	IF OBJECT_ID(N''[test].[_fail]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[_fail];
	IF OBJECT_ID(N''[test].[is_equal]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[is_equal];
	IF OBJECT_ID(N''[test].[is_equals]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[is_equals];
	IF OBJECT_ID(N''[test].[is_float_equal]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[is_float_equal];
	IF OBJECT_ID(N''[test].[is_float_equals]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[is_float_equals];
	IF OBJECT_ID(N''[test].[is_null]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[is_null];
	IF OBJECT_ID(N''[test].[is_not_null]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[is_not_null];
	IF OBJECT_ID(N''[test].[is_json_equal]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[is_json_equal];
	IF OBJECT_ID(N''[test].[is_equal_openjson]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[is_equal_openjson];
	IF OBJECT_ID(N''[test].[normalize_json]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[normalize_json];
	IF OBJECT_ID(N''[test].[normalize_number]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[normalize_number];
	IF OBJECT_ID(N''[test].[openjson_compare_value]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[openjson_compare_value];
	IF OBJECT_ID(N''[test].[format_message]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[format_message];
	IF OBJECT_ID(N''[test].[throw_error]'', N''FN'') IS NOT NULL
		DROP FUNCTION [test].[throw_error];

	PRINT N''T-TEST uninstalled. User objects and schemas retained.'';
END TRY
BEGIN CATCH
	THROW;
END CATCH;
';
