-- Install T-TEST first. Four static tests; no vectors or dimensions.
SET QUOTED_IDENTIFIER ON;
GO

CREATE OR ALTER PROCEDURE [tests].[sqrt@example_four]
AS
BEGIN
    DECLARE @actual float;

    -- Act
    SET @actual = SQRT(4);

    -- Assert
    EXEC test.assert_equals 'SQRT(4) should be 2', 2, @actual;
END;
GO

CREATE OR ALTER PROCEDURE [tests].[sqrt@example_sixteen]
AS
BEGIN
    DECLARE @input float, @expected float, @actual float;

    -- Arrange
    SET @input = 16;
    SET @expected = 4;

    -- Act
    SET @actual = SQRT(@input);

    -- Assert
    EXEC test.assert_equals 'SQRT(16) should be 4', @expected, @actual;
END;
GO

CREATE OR ALTER PROCEDURE [tests].[sqrt@example_fractional]
AS
BEGIN
    DECLARE @input float, @expected float, @actual float;

    -- Arrange
    SET @input = 20;
    SET @expected = 4.47;

    -- Act
    SET @actual = SQRT(@input);

    -- Assert
    EXEC test.assert_float_equals 'SQRT(20) should be approximately 4.47', @expected, @actual, 0.005;
END;
GO

CREATE OR ALTER PROCEDURE [tests].[sqrt@example_negative_input]
AS
BEGIN
    DECLARE @input float, @actual float, @expected_number int;

    -- Arrange
    SET @input = -1;
    SET @expected_number = 3623;

    -- Act
    BEGIN TRY
        SET @actual = SQRT(@input);
        EXEC test.fail 'The SQRT() function should fail before this line';
    END TRY
    BEGIN CATCH
        -- Assert
        EXEC test.assert_error 'SQRT(-1) must reject negative input',
            @expected_number = @expected_number;
    END CATCH;
END;
GO

-- EXEC test.run @test_names =
--     '[tests].[sqrt@example_four]|[tests].[sqrt@example_sixteen]|[tests].[sqrt@example_fractional]|[tests].[sqrt@example_negative_input]';

EXEC test.run @test_names = 'tests.sqrt@%';
