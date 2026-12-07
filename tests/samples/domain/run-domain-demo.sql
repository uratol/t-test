-- Disposable domain demo: one guarded batch, no GO separators.
IF OBJECT_ID(N'dbo.DimCustomer') IS NOT NULL
    OR OBJECT_ID(N'[tests].[dbo.DimCustomer@email_is_valid]') IS NOT NULL
    OR OBJECT_ID(N'[tests].[dbo.DimCustomer@name_is_unique]') IS NOT NULL
    THROW 51090, 'Use unused table and rule names for the domain demo.', 1;
IF OBJECT_ID(N'test.run', N'P') IS NULL OR OBJECT_ID(N'test.assert_error', N'P') IS NULL
    THROW 51090, 'Install T-TEST before running the domain demo.', 1;
IF CAST(SERVERPROPERTY('EngineEdition') AS int) <> 11
    AND (TRY_CONVERT(int, SERVERPROPERTY('ProductMajorVersion')) < 17
        OR (SELECT compatibility_level FROM sys.databases WHERE database_id = DB_ID()) < 170)
    THROW 51090, 'Domain email demo requires SQL Server 2025 compatibility 170 or Warehouse regex support.', 1;

DECLARE @table_owned bit = 0, @email_owned bit = 0, @unique_owned bit = 0;
BEGIN TRY
    CREATE TABLE dbo.DimCustomer (
        CustomerID int NOT NULL, CustomerName varchar(100) NULL, Email varchar(254) NULL);
    SET @table_owned = 1;
    INSERT dbo.DimCustomer VALUES
        (1, 'Customer A', 'customer.a@example.com'),
        (2, 'Customer B', 'customer.b@example.com'),
        (3, 'Customer C', 'customer.c@example.com');
    EXEC(N'CREATE PROCEDURE [tests].[dbo.DimCustomer@email_is_valid] AS
    BEGIN
        SET NOCOUNT ON;
        DECLARE @invalid_emails int;

        -- Arrange
        --N/A

        -- Act
        SELECT @invalid_emails = COUNT(*) FROM dbo.DimCustomer
        WHERE Email IS NULL OR NOT REGEXP_LIKE(Email, ''^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'');

        -- Assert
        EXEC test.assert_equals N''DimCustomer emails must match the email pattern'', 0, @invalid_emails;
    END;');
    SET @email_owned = 1;
    EXEC(N'CREATE PROCEDURE [tests].[dbo.DimCustomer@name_is_unique] AS
    BEGIN
        SET NOCOUNT ON;
        DECLARE @duplicate_name_groups int;

        -- Arrange
        --N/A

        -- Act
        SELECT @duplicate_name_groups = COUNT(*) FROM
            (SELECT CustomerName FROM dbo.DimCustomer GROUP BY CustomerName HAVING COUNT(*) > 1) duplicate_names;

        -- Assert
        EXEC test.assert_equals N''DimCustomer names must be unique'', 0, @duplicate_name_groups;
    END;');
    SET @unique_owned = 1;
    EXEC test.run @test_names = N'[tests].[dbo.DimCustomer@email_is_valid]|[tests].[dbo.DimCustomer@name_is_unique]';
    INSERT dbo.DimCustomer VALUES (4, 'Customer D', 'not-an-email'), (5, 'Customer A', 'customer.a2@example.com');
    BEGIN TRY
        EXEC [tests].[dbo.DimCustomer@email_is_valid];
        EXEC test.fail_no_error;
    END TRY
    BEGIN CATCH
        EXEC test.assert_error N'The email rule must reject malformed data', 70001,
            N'Unit-test fail: DimCustomer emails must match the email pattern%';
    END CATCH;
    BEGIN TRY
        EXEC [tests].[dbo.DimCustomer@name_is_unique];
        EXEC test.fail_no_error;
    END TRY
    BEGIN CATCH
        EXEC test.assert_error N'The uniqueness rule must reject repeated names', 70001,
            N'Unit-test fail: DimCustomer names must be unique%';
    END CATCH;
    DELETE dbo.DimCustomer WHERE CustomerID IN (4, 5);
    EXEC test.run @test_names = N'[tests].[dbo.DimCustomer@email_is_valid]|[tests].[dbo.DimCustomer@name_is_unique]';
END TRY
BEGIN CATCH
    IF @email_owned = 1 DROP PROCEDURE [tests].[dbo.DimCustomer@email_is_valid];
    IF @unique_owned = 1 DROP PROCEDURE [tests].[dbo.DimCustomer@name_is_unique];
    IF @table_owned = 1 DROP TABLE dbo.DimCustomer;
    THROW;
END CATCH;
DROP PROCEDURE [tests].[dbo.DimCustomer@email_is_valid];
DROP PROCEDURE [tests].[dbo.DimCustomer@name_is_unique];
DROP TABLE dbo.DimCustomer;
