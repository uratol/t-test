-- SQL Server 2022+ API compatibility and named-argument checks.
-- Run install.sql first, outside a transaction and without caller registration tables.
SET NOCOUNT ON;
IF @@TRANCOUNT > 0
    THROW 51090, 'Run api-tests.sql outside a transaction.', 1;
IF OBJECT_ID(N'tempdb..#test_vectors') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#test_dimension_values') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#api_callbacks') IS NOT NULL
    THROW 51090, 'API checks require no caller fixture tables.', 1;

DECLARE @signature nvarchar(max), @formatted nvarchar(max),
    @previous_scope sql_variant = SESSION_CONTEXT(N'ttest:vectors:scope'),
    @reset_errors int = 0;
DECLARE @power_name nvarchar(517) =
        QUOTENAME(OBJECT_SCHEMA_NAME(OBJECT_ID(N'[tests].[power@vectors]'))) + N'.'
        + QUOTENAME(OBJECT_NAME(OBJECT_ID(N'[tests].[power@vectors]'))),
    @replicate_name nvarchar(517) =
        QUOTENAME(OBJECT_SCHEMA_NAME(OBJECT_ID(N'[tests].[replicate@dimensions]'))) + N'.'
        + QUOTENAME(OBJECT_NAME(OBJECT_ID(N'[tests].[replicate@dimensions]')));
DECLARE @alias_cases TABLE (
    left_value nvarchar(max), right_value nvarchar(max), expected bit, actual bit
);
DECLARE @parameters TABLE (
    object_name sysname, position int, name sysname, type_name sysname,
    max_length smallint, is_output bit
);
INSERT @parameters VALUES
    (N'run', 5, N'@max_failures', N'int', 4, 0),
    (N'run', 6, N'@before_each_sql', N'nvarchar', -1, 0),
    (N'run', 8, N'@tested_object_schemas', N'nvarchar', -1, 0),
    (N'run', 9, N'@exclude_tested_object_schemas', N'nvarchar', -1, 0),
    (N'run', 10, N'@after_each_sql', N'nvarchar', -1, 0),
    (N'run', 11, N'@before_all_sql', N'nvarchar', -1, 0),
    (N'run', 12, N'@after_all_sql', N'nvarchar', -1, 0),
    (N'run', 13, N'@registration_scope', N'nvarchar', -1, 0),
    (N'vector', 2, N'@arguments_sql', N'nvarchar', -1, 0),
    (N'dimension', 3, N'@values_json', N'nvarchar', -1, 0),
    (N'assert_signature', 2, N'@expected_schema_signature', N'nvarchar', -1, 0),
    (N'assert_signature', 3, N'@actual_query', N'nvarchar', -1, 0),
    (N'assert_schema_equals', 2, N'@expected_query', N'nvarchar', -1, 0),
    (N'assert_schema_equals', 3, N'@actual_query', N'nvarchar', -1, 0),
    (N'get_query_schema', 3, N'@schema_signature', N'nvarchar', -1, 1),
    (N'format_message', 1, N'@message', N'nvarchar', -1, 0),
    (N'set_registration_scope', 1, N'@scope', N'nvarchar', -1, 0),
    (N'clear_registrations', 1, N'@test_name', N'nvarchar', -1, 0),
    (N'is_float_equal', 3, N'@tolerance', N'float', 8, 0);

INSERT @parameters VALUES
    (N'assert_not_equals', 1, N'@message', N'nvarchar', -1, 0),
    (N'assert_not_equals', 2, N'@expected', N'nvarchar', -1, 0),
    (N'assert_not_equals', 3, N'@actual', N'nvarchar', -1, 0),
    (N'assert_like', 1, N'@message', N'nvarchar', -1, 0),
    (N'assert_like', 2, N'@expected_pattern', N'nvarchar', -1, 0),
    (N'assert_like', 3, N'@actual', N'nvarchar', -1, 0),
    (N'assert_object_exists', 1, N'@message', N'nvarchar', -1, 0),
    (N'assert_object_exists', 2, N'@object_name', N'nvarchar', 1552, 0),
    (N'assert_object_does_not_exist', 1, N'@message', N'nvarchar', -1, 0),
    (N'assert_object_does_not_exist', 2, N'@object_name', N'nvarchar', 1552, 0),
    (N'assert_empty_table', 1, N'@message', N'nvarchar', -1, 0),
    (N'assert_empty_table', 2, N'@table_name', N'nvarchar', 1552, 0),
    (N'assert_equals_table', 1, N'@message', N'nvarchar', -1, 0),
    (N'assert_equals_table', 2, N'@expected_table', N'nvarchar', 1552, 0),
    (N'assert_equals_table', 3, N'@actual_table', N'nvarchar', 1552, 0);

-- Arrange
--N/A

-- Act
SELECT @signature = STRING_AGG(CONVERT(nvarchar(max), expected.object_name), N', ')
FROM @parameters expected
LEFT JOIN sys.parameters actual
    ON actual.object_id = OBJECT_ID(QUOTENAME(N'test') + N'.' + QUOTENAME(expected.object_name))
    AND actual.parameter_id = expected.position
WHERE actual.name IS NULL OR actual.name COLLATE Latin1_General_100_BIN2 <> expected.name COLLATE Latin1_General_100_BIN2
    OR TYPE_NAME(actual.user_type_id) <> expected.type_name
    OR actual.max_length <> expected.max_length OR actual.is_output <> expected.is_output;

-- Assert
IF @signature IS NOT NULL
    THROW 51091, 'Renamed API parameters changed position, type or OUTPUT semantics.', 1;
IF OBJECT_ID(N'test.set_scope') IS NOT NULL OR OBJECT_ID(N'test.reset') IS NOT NULL
    OR OBJECT_ID(N'test.is_float_equals') IS NOT NULL
    OR OBJECT_ID(N'test.assert_schema') IS NOT NULL
    OR OBJECT_ID(N'test.assert_query_schemas_equal') IS NOT NULL
    OR OBJECT_ID(N'test.assert_schema_signature') IS NOT NULL
    OR OBJECT_ID(N'[tests].[test.assert_query_schemas_equal]') IS NOT NULL
    OR OBJECT_ID(N'[tests].[test.assert_schema_equals]', N'P') IS NULL
    THROW 51091, 'Retired API names remain installed.', 1;
IF (SELECT COUNT(*) FROM sys.procedures WHERE schema_id = SCHEMA_ID(N'test')) <> 25
    OR (SELECT COUNT(*) FROM sys.objects WHERE schema_id = SCHEMA_ID(N'test') AND type = 'FN') <> 9
    OR (SELECT COUNT(*) FROM sys.views WHERE schema_id = SCHEMA_ID(N'test')) <> 2
    THROW 51091, 'The public API module inventory changed.', 1;
IF test.is_equal(N'01', N'1') IS DISTINCT FROM 1
    OR test.is_float_equal(1, 1.125, 0.125) IS DISTINCT FROM 1
    OR test.is_float_equal(1, 1.125, 0.1) IS DISTINCT FROM 0
    THROW 51091, 'Canonical equality or float predicates changed behavior.', 1;

-- Arrange
INSERT @alias_cases (left_value, right_value, expected) VALUES
    (N'01', N'1', 1),
    (NULL, NULL, 1),
    (NULL, N'', 0),
    (N'', NULL, 0),
    (N'left', N'right', 0),
    (N'{"a":1,"b":2}', N'{"b":2,"a":1}', 1),
    (N'[1,2]', N'[2,1]', 0);

-- Act
UPDATE @alias_cases SET actual = test.is_equals(left_value, right_value);

-- Assert
IF EXISTS (SELECT 1 FROM @alias_cases WHERE actual IS DISTINCT FROM expected)
    THROW 51091, 'Equality compatibility alias changed behavior on NULLs, mismatches or JSON.', 1;

-- Arrange
SET @signature = NULL;

-- Act
EXEC test.get_query_schema @message = N'Named OUTPUT', @query = N'SELECT 1 AS id',
    @schema_signature = @signature OUTPUT;
EXEC test.assert_signature @message = N'Named signature',
    @expected_schema_signature = N'[id] int', @actual_query = N'SELECT 99 AS id';
EXEC test.assert_schema_equals @message = N'Named reference query',
    @expected_query = N'SELECT 1 AS id', @actual_query = N'SELECT 99 AS id';
SET @formatted = test.format_message(N'Value %1', 42, DEFAULT, DEFAULT, DEFAULT);

-- Assert
IF @signature IS DISTINCT FROM N'[id] int' OR @formatted IS DISTINCT FROM N'Value 42'
    THROW 51091, 'Schema/formatter API results changed.', 1;

-- Arrange
CREATE TABLE #test_vectors (
    procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    parameters varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL
);
CREATE TABLE #test_dimension_values (
    procedure_name varchar(2048) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    parameter_name varchar(512) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL,
    value varchar(max) COLLATE Latin1_General_100_BIN2_UTF8 NOT NULL
);
CREATE TABLE #api_callbacks (marker int);
BEGIN TRY
    -- Act
    EXEC test.set_registration_scope @scope = N'session';
    EXEC test.vector @test_name = N'[tests].[replicate@dimensions]', @arguments_sql = N'2,N''ab''';
    EXEC test.dimension @test_name = N'[tests].[replicate@dimensions]',
        @parameter_name = N'@number', @values_json = N'[1,2]';
    EXEC test.run @test_names = N'[tests].[replicate@dimensions]',
        @max_failures = 1, @before_each_sql = N'INSERT #api_callbacks VALUES (1);';

    -- Assert
    IF (SELECT COUNT(*) FROM #api_callbacks) <> 3
        OR (SELECT COUNT(*) FROM #test_vectors) <> 1
        OR (SELECT COUNT(*) FROM #test_dimension_values) <> 2
            THROW 51091, 'API check failed: named registration/runner arguments changed invocation behavior.', 1;

    -- Arrange
    DELETE #api_callbacks;

    -- Act
    EXEC test.run @test_names=N'[tests].[replicate@dimensions]',
        @registration_scope=N'global', @before_each_sql=N'INSERT #api_callbacks VALUES(1);';

    -- Assert
    IF (SELECT COUNT(*) FROM #api_callbacks) <> 1
        OR CONVERT(nvarchar(4000),SESSION_CONTEXT(N'ttest:vectors:scope')) <> N'session'
        THROW 51091, 'Run scope override must bypass session cases without changing connection scope.', 1;
    BEGIN TRY
        EXEC test.run @test_names=N'[tests].[replicate@dimensions]', @registration_scope=N'global ';
        THROW 51091, 'Padded scope override was accepted.', 1;
    END TRY
    BEGIN CATCH
        IF ERROR_NUMBER() <> 70000 THROW;
    END CATCH;

    -- Arrange
        EXEC test.vector N'[tests].[power@vectors]', N'2,3,8';
        EXEC test.dimension N'[tests].[power@vectors]', N'@base', N'[2]';

        -- Act
        BEGIN TRY
            EXEC test.clear_registrations NULL;
        END TRY
        BEGIN CATCH
            IF ERROR_NUMBER() <> 70000 THROW;
            SET @reset_errors += 1;
        END CATCH;
        BEGIN TRY
            EXEC(N'EXEC test.clear_registrations;');
        END TRY
        BEGIN CATCH
            IF ERROR_NUMBER() <> 201 THROW;
            SET @reset_errors += 1;
        END CATCH;
        BEGIN TRY
            EXEC test.clear_registrations N'';
        END TRY
        BEGIN CATCH
            IF ERROR_NUMBER() <> 70000 THROW;
            SET @reset_errors += 1;
        END CATCH;

        -- Assert
        IF @reset_errors <> 3 OR (SELECT COUNT(*) FROM #test_vectors) <> 2
            OR (SELECT COUNT(*) FROM #test_dimension_values) <> 3
            THROW 51091, 'API check failed: unsafe targeted reset was accepted or changed registrations.', 1;

        -- Arrange
        --N/A

    -- Act
    EXEC test.clear_registrations @test_name = N'[tests].[replicate@dimensions]';

    -- Assert
    IF EXISTS (SELECT 1 FROM #test_vectors WHERE procedure_name = @replicate_name)
        OR EXISTS (SELECT 1 FROM #test_dimension_values WHERE procedure_name = @replicate_name)
        OR (SELECT COUNT(*) FROM #test_vectors WHERE procedure_name = @power_name) <> 1
        OR (SELECT COUNT(*) FROM #test_dimension_values WHERE procedure_name = @power_name) <> 1
        OR CONVERT(nvarchar(7), SESSION_CONTEXT(N'ttest:vectors:scope')) IS DISTINCT FROM N'session'
        THROW 51091, 'API check failed: targeted cleanup changed scope or unrelated registrations.', 1;

    -- Arrange
    --N/A

    -- Act
    EXEC test.clear_all_registrations;

    -- Assert
    IF EXISTS (SELECT 1 FROM #test_vectors) OR EXISTS (SELECT 1 FROM #test_dimension_values)
        OR CONVERT(nvarchar(7), SESSION_CONTEXT(N'ttest:vectors:scope')) IS DISTINCT FROM N'session'
        THROW 51091, 'API check failed: all-tests cleanup did not clear both stores or changed scope.', 1;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    EXEC sys.sp_set_session_context @key = N'ttest:vectors:scope', @value = @previous_scope;
    DROP TABLE #api_callbacks, #test_dimension_values, #test_vectors;
    THROW;
END CATCH;
EXEC sys.sp_set_session_context @key = N'ttest:vectors:scope', @value = @previous_scope;
DROP TABLE #api_callbacks, #test_dimension_values, #test_vectors;
PRINT N'API_PASS: renamed signatures, named calls, compatibility alias and registration behavior.';
