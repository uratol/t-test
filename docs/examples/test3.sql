-- Install T-TEST first. Run in a dedicated test database, without parallel executions.
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE [tests].[ddl@table_lifecycle]
AS
BEGIN
    DECLARE @actual_count bigint;

    -- Arrange
    EXEC test.assert_object_does_not_exist 'tests.ddl_example should not exist before CREATE TABLE',
        'tests.ddl_example';

    BEGIN TRY
        -- Act
        CREATE TABLE tests.ddl_example (id int, name varchar(50));

        -- Assert
        EXEC test.assert_object_exists 'tests.ddl_example should exist after CREATE TABLE',
            'tests.ddl_example';
        EXEC test.assert_signature 'tests.ddl_example should have id and name columns after CREATE TABLE',
            '[id] int, [name] varchar(50)',
            'SELECT * FROM tests.ddl_example';
        EXEC test.assert_empty_table 'tests.ddl_example should be empty before INSERT',
            'tests.ddl_example';

        -- Act
        INSERT tests.ddl_example (id, name) VALUES (1, 'First'), (2, 'Second');
        SELECT @actual_count = COUNT_BIG(*) FROM tests.ddl_example;

        -- Assert
        EXEC test.assert_equals 'tests.ddl_example should contain two rows after INSERT', 2, @actual_count;


        -- Act
        ALTER TABLE tests.ddl_example ADD amount decimal(10,2) NULL;

        -- Assert
        EXEC test.assert_signature 'tests.ddl_example should include the amount column after ALTER TABLE',
            '[id] int, [name] varchar(50), [amount] decimal(10,2)',
            'SELECT * FROM tests.ddl_example';

        -- Act
        DROP TABLE tests.ddl_example;

        -- Assert
        EXEC test.assert_object_does_not_exist 'tests.ddl_example should not exist after DROP TABLE',
            'tests.ddl_example';
    END TRY
    BEGIN CATCH
        DROP TABLE IF EXISTS tests.ddl_example;
        THROW;
    END CATCH;
END;
GO

EXEC test.run @test_names = 'tests.ddl@table_lifecycle';
