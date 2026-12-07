-- Install T-TEST first. The data comparison requires SQL Server.
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE [tests].[sys.objects@example_table_schema]
AS
BEGIN
    DECLARE @expected_query nvarchar(max), @actual_query nvarchar(max);

    -- Arrange
    SET @expected_query = '
        SELECT object_id, name, schema_id, type
        FROM sys.tables';

    -- Act
    SET @actual_query = '
        SELECT object_id, name, schema_id, type
        FROM sys.objects
        WHERE type = ''U''';

    -- Assert
    EXEC test.assert_schema_equals
        'sys.tables and sys.objects should return the same columns',
        @expected_query, @actual_query;
END;
GO

CREATE OR ALTER PROCEDURE [tests].[sys.objects@example_view_data]
AS
BEGIN
    DECLARE @expected_query nvarchar(max), @actual_query nvarchar(max);

    -- Arrange
    SET @expected_query = '
        SELECT object_id, name, schema_id, type
        FROM sys.views
        ORDER BY object_id';

    -- Act
    SET @actual_query = '
        SELECT object_id, name, schema_id, type
        FROM sys.objects
        WHERE type = ''V''
        ORDER BY object_id';

    -- Assert
    EXEC test.assert_resultset_equals
        'sys.views and sys.objects should return the same view rows',
        @expected_query, @actual_query;
END;
GO

CREATE OR ALTER PROCEDURE [tests].[sys.objects@example_table_signature]
AS
BEGIN
    DECLARE @expected_signature nvarchar(max), @actual_query nvarchar(max);

    -- Arrange
    SET @expected_signature = '[object_id] int, [name] nvarchar(128), [schema_id] int, [type] char(2)';

    -- Act
    SET @actual_query = '
        SELECT object_id, name, schema_id, type
        FROM sys.tables';

    -- Assert
    EXEC test.assert_signature
        'sys.tables should return the declared column names and types',
        @expected_signature, @actual_query;
END;
GO

EXEC test.run @test_names =
    '[tests].[sys.objects@example_table_schema]|[tests].[sys.objects@example_view_data]|[tests].[sys.objects@example_table_signature]';
