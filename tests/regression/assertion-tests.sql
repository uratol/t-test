-- SQL Server 2022+ assertion contracts, including failure paths and probe cleanup.
-- Run install.sql first, then this entire file outside a transaction.
-- Expected errors are caught and checked independently of framework assertions.
SET NOCOUNT ON;
IF @@TRANCOUNT > 0 OR (@@OPTIONS & 2) = 2
    THROW 51090, 'Run assertion-tests.sql outside a transaction with IMPLICIT_TRANSACTIONS OFF.', 1;
SET XACT_ABORT OFF;
IF OBJECT_ID(N'test.assert_resultset_equals', N'P') IS NULL
    OR OBJECT_ID(N'test.get_query_schema', N'P') IS NULL
    OR OBJECT_ID(N'test.assert_schema_signature', N'P') IS NULL
    OR OBJECT_ID(N'test.assert_query_schemas_equal', N'P') IS NULL
    OR OBJECT_ID(N'test.assert_not_equals', N'P') IS NULL
    OR OBJECT_ID(N'test.assert_like', N'P') IS NULL
    OR OBJECT_ID(N'test.assert_object_exists', N'P') IS NULL
    OR OBJECT_ID(N'test.assert_object_does_not_exist', N'P') IS NULL
    OR OBJECT_ID(N'test.assert_empty_table', N'P') IS NULL
    OR OBJECT_ID(N'test.assert_equals_table', N'P') IS NULL
    THROW 51090, 'Install the framework before running assertion checks.', 1;

DECLARE @cases TABLE (
    id int IDENTITY(1,1), name nvarchar(100), api char(1),
    expected nvarchar(max), actual nvarchar(max),
    error_number int, error_pattern nvarchar(300),
    message nvarchar(max), expected_diagnostic nvarchar(max), tolerance float
);
DECLARE @probes TABLE (object_id int);
DECLARE @i int = 1, @count int, @name nvarchar(100), @api char(1),
    @expected nvarchar(max), @actual nvarchar(max), @schema nvarchar(max),
    @expected_error int, @expected_pattern nvarchar(300),
    @error int, @error_state int, @error_message nvarchar(max), @failure nvarchar(2048),
    @whitespace nvarchar(4) = N' ' + NCHAR(9) + NCHAR(10) + NCHAR(13),
    @long_query nvarchar(max), @max_pattern nvarchar(max),
    @expected_created bit = 0, @actual_created bit = 0, @different_created bit = 0,
    @wide_expected_created bit = 0, @wide_actual_created bit = 0,
    @wide_expected_view_created bit = 0, @wide_actual_view_created bit = 0,
    @wide_different_view_created bit = 0, @invalid_name nvarchar(776),
    @width_created bit = 0, @dbo_binding_created bit = 0, @probe_leaked bit = 0,
    @punct_table_created bit = 0, @punct_proc_created bit = 0,
    @punct_table_name nvarchar(128) = N'_assert_Price' + NCHAR(55357) + NCHAR(56832) + NCHAR(65312) + N'Year',
    @punct_table nvarchar(258), @punct_proc nvarchar(258),
    @width_name nvarchar(258) = QUOTENAME(NCHAR(65283) + N'_assert_width'),
    @width_qualified nvarchar(300), @fixture_sql nvarchar(max), @preview_marker int,
    @emoji nvarchar(2) = NCHAR(55357) + NCHAR(56832),
    @long_pattern nvarchar(max), @long_actual nvarchar(max),
    @unicode_pattern nvarchar(max), @unicode_actual nvarchar(max), @short_emoji_value nvarchar(max),
    @call_message nvarchar(max), @expected_diagnostic nvarchar(max),
    @float_expected float, @float_actual float, @tolerance float;

SET @width_qualified = N'dbo.' + @width_name;
SET @punct_table = N'dbo.' + QUOTENAME(@punct_table_name);
SET @punct_proc = N'tests.' + QUOTENAME(N'dbo.' + @punct_table_name + N'@literal');

IF OBJECT_ID(N'tempdb..#assert_expected') IS NOT NULL OR OBJECT_ID(N'tempdb..#assert_actual') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#assert_duplicates') IS NOT NULL OR OBJECT_ID(N'tempdb..#assert_values') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#assert_empty') IS NOT NULL OR OBJECT_ID(N'tempdb..#assert_schema') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#assert_xml') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#assert_variant') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#assert_regular_copy') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#assert_type') IS NOT NULL OR OBJECT_ID(N'tempdb..#assert_length') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#assert_edge_expected') IS NOT NULL OR OBJECT_ID(N'tempdb..#assert_edge_actual') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#assert_edge_encoding') IS NOT NULL OR OBJECT_ID(N'tempdb..#assert_edge_binary') IS NOT NULL
    OR OBJECT_ID(N'tempdb..#assert_edge_offset') IS NOT NULL OR OBJECT_ID(N'tempdb..#assert_edge_long') IS NOT NULL
    OR OBJECT_ID(N'test._assert_table_expected') IS NOT NULL
    OR OBJECT_ID(N'dbo._assert_table_expected') IS NOT NULL
    OR OBJECT_ID(@punct_table) IS NOT NULL OR OBJECT_ID(@punct_proc) IS NOT NULL
    OR OBJECT_ID(N'test._assert_table_actual') IS NOT NULL
    OR OBJECT_ID(N'test._assert_table_different') IS NOT NULL
    OR OBJECT_ID(N'test._assert_wide_expected') IS NOT NULL OR OBJECT_ID(N'test._assert_wide_actual') IS NOT NULL
    OR OBJECT_ID(N'test._assert_wide_expected_view') IS NOT NULL OR OBJECT_ID(N'test._assert_wide_actual_view') IS NOT NULL
    OR OBJECT_ID(N'test._assert_wide_different_view') IS NOT NULL
    OR OBJECT_ID(@width_name) IS NOT NULL OR OBJECT_ID(@width_qualified) IS NOT NULL
    THROW 51090, 'Assertion fixture names already exist; nothing was overwritten.', 1;

BEGIN TRY
SET @fixture_sql = N'CREATE TABLE ' + @punct_table + N' (id int);';
EXEC(@fixture_sql);
SET @punct_table_created = 1;
SET @fixture_sql = N'CREATE PROC ' + @punct_proc + N' AS RETURN;';
EXEC(@fixture_sql);
SET @punct_proc_created = 1;
CREATE TABLE dbo._assert_table_expected (id int);
SET @dbo_binding_created = 1;
SET @fixture_sql = N'CREATE TABLE ' + @width_qualified + N'(id int);';
EXEC(@fixture_sql);
SET @width_created = 1;
CREATE TABLE test._assert_table_expected (id int NOT NULL, [odd]]name] nvarchar(20) COLLATE Latin1_General_100_BIN2);
SET @expected_created = 1;
CREATE TABLE test._assert_table_actual (id int NULL, [odd]]name] nvarchar(20) COLLATE Latin1_General_100_CI_AS);
SET @actual_created = 1;
CREATE TABLE test._assert_table_different (id int NULL, [odd]]name] nvarchar(20) COLLATE Latin1_General_100_CI_AS);
SET @different_created = 1;
INSERT test._assert_table_expected VALUES (1, N'a'), (1, N'a'), (2, NULL);
INSERT test._assert_table_actual VALUES (2, NULL), (1, N'a'), (1, N'a');
INSERT test._assert_table_different VALUES (1, N'a'), (2, NULL), (2, NULL);

CREATE TABLE test._assert_wide_expected(id int, value binary(5000));
SET @wide_expected_created = 1;
CREATE TABLE test._assert_wide_actual(id int, value binary(5000));
SET @wide_actual_created = 1;
INSERT test._assert_wide_expected VALUES (1, 0x01), (2, 0x02);
INSERT test._assert_wide_actual SELECT * FROM test._assert_wide_expected;
EXEC(N'CREATE VIEW test._assert_wide_expected_view AS SELECT a.value AS first_value, b.value AS second_value
    FROM test._assert_wide_expected a JOIN test._assert_wide_expected b ON a.id = b.id;');
SET @wide_expected_view_created = 1;
EXEC(N'CREATE VIEW test._assert_wide_actual_view AS SELECT a.value AS first_value, b.value AS second_value
    FROM test._assert_wide_actual a JOIN test._assert_wide_actual b ON a.id = b.id;');
SET @wide_actual_view_created = 1;
EXEC(N'CREATE VIEW test._assert_wide_different_view AS SELECT
    CONVERT(binary(5000), STUFF(a.value, 5000, 1, 0x03)) AS first_value, b.value AS second_value
    FROM test._assert_wide_actual a JOIN test._assert_wide_actual b ON a.id = b.id;');
SET @wide_different_view_created = 1;

CREATE TABLE #assert_expected (id int, value nvarchar(max));
CREATE TABLE #assert_actual (id int, value nvarchar(max));
CREATE TABLE #assert_duplicates (id int, value nvarchar(max));
CREATE TABLE #assert_values (id int, value nvarchar(max));
CREATE TABLE #assert_empty (id int, value nvarchar(max));
CREATE TABLE #assert_schema (value nvarchar(max), id int);
CREATE TABLE #assert_xml (value xml);
CREATE TABLE #assert_variant (value sql_variant);
INSERT #assert_expected VALUES (1, N'a'), (1, N'a'), (2, NULL);
INSERT #assert_actual VALUES (2, NULL), (1, N'a'), (1, N'a');
INSERT #assert_duplicates VALUES (1, N'a'), (2, NULL), (2, NULL);
INSERT #assert_values VALUES (1, N'a'), (1, N'a'), (2, N'not null');
CREATE TABLE #assert_regular_copy (id int, [odd]]name] nvarchar(20));
INSERT #assert_regular_copy SELECT * FROM test._assert_table_actual;

CREATE TABLE #assert_type (id bigint, value nvarchar(max));
CREATE TABLE #assert_length (id int, value nvarchar(20));
CREATE TABLE #assert_edge_expected (
    text_value varchar(20) COLLATE Latin1_General_100_CI_AS_SC_UTF8,
    bytes_value varbinary(max), offset_value datetimeoffset(0), long_value nvarchar(max));
CREATE TABLE #assert_edge_actual (
    text_value varchar(20) COLLATE Latin1_General_100_CI_AS_SC_UTF8,
    bytes_value varbinary(max), offset_value datetimeoffset(0), long_value nvarchar(max));
CREATE TABLE #assert_edge_encoding (
    text_value varchar(20) COLLATE Latin1_General_100_CI_AS_SC_UTF8,
    bytes_value varbinary(max), offset_value datetimeoffset(0), long_value nvarchar(max));
CREATE TABLE #assert_edge_binary (
    text_value varchar(20) COLLATE Latin1_General_100_CI_AS_SC_UTF8,
    bytes_value varbinary(max), offset_value datetimeoffset(0), long_value nvarchar(max));
CREATE TABLE #assert_edge_offset (
    text_value varchar(20) COLLATE Latin1_General_100_CI_AS_SC_UTF8,
    bytes_value varbinary(max), offset_value datetimeoffset(0), long_value nvarchar(max));
CREATE TABLE #assert_edge_long (
    text_value varchar(20) COLLATE Latin1_General_100_CI_AS_SC_UTF8,
    bytes_value varbinary(max), offset_value datetimeoffset(0), long_value nvarchar(max));
INSERT #assert_edge_expected VALUES (NCHAR(1046), 0x01, '2024-01-01T14:00:00+02:00',
    REPLICATE(CONVERT(nvarchar(max), N'x'), 6000));
INSERT #assert_edge_actual SELECT * FROM #assert_edge_expected;
INSERT #assert_edge_encoding SELECT NCHAR(1065), bytes_value, offset_value, long_value FROM #assert_edge_expected;
INSERT #assert_edge_binary SELECT text_value, 0x0100, offset_value, long_value FROM #assert_edge_expected;
INSERT #assert_edge_offset SELECT text_value, bytes_value, '2024-01-01T12:00:00+00:00', long_value FROM #assert_edge_expected;
INSERT #assert_edge_long SELECT text_value, bytes_value, offset_value, long_value + N'y' FROM #assert_edge_expected;

-- D: result data, Q: query schemas, S: explicit schema, G: metadata reader.
INSERT @cases (name, api, expected, actual, error_number, error_pattern) VALUES
    (N'empty data', 'D', N'SELECT 1 AS value WHERE 1 = 0', N'SELECT 2 AS value WHERE 1 = 0', 0, NULL),
    (N'property ordering', 'D', N'SELECT 1 AS id, N''text'' AS value', N'SELECT N''text'' AS value, 1 AS id', 0, NULL),
    (N'padded JSON alias is distinct', 'D', N'SELECT 7 AS [id]', N'SELECT 7 AS [id ]', 70001, N'%Unit-test fail:%'),
    (N'JSON alias case is distinct', 'D', N'SELECT 1 AS id', N'SELECT 1 AS ID', 70001, N'%Unit-test fail:%'),
    (N'dotted JSON alias case is distinct', 'D', N'SELECT 1 AS [x.id]', N'SELECT 1 AS [x.ID]', 70001, N'%Unit-test fail:%'),
    (N'identical dotted JSON alias', 'D', N'SELECT 1 AS [x.id]', N'SELECT 1 AS [x.id]', 0, NULL),
    (N'deep JSON alias case is distinct', 'D', N'SELECT 1 AS [x.y.id]', N'SELECT 1 AS [x.y.ID]', 70001, N'%Unit-test fail:%'),
    (N'JSON number exponent spelling is exact', 'J', N'[1e0]', N'[1E0]', 0, NULL),
    (N'serialized projection identity', 'D', N'SELECT 1 AS [x.id],2 AS [x.n]',
        N'SELECT JSON_QUERY(N''{"id":1,"n":2}'') AS x', 0, NULL),
    (N'projection metadata detects collapsed columns', 'Q', N'SELECT 1 AS [x.id],2 AS [x.n]',
        N'SELECT JSON_QUERY(N''{"id":1,"n":2}'') AS x', 70001, N'%schema%'),
    (N'data delimiter before line comment', 'D', N'SELECT 1 AS id', N'SELECT 1 AS id; -- trailing comment', 0, NULL),
    (N'data delimiter before nested block comment', 'D', N'SELECT 1 AS id',
        N'SELECT 1 AS id; /* outer /* inner */ tail */', 0, NULL),
    (N'quoted delimiter and comment tokens', 'D', N'SELECT N'';--/*''''x'' AS [id;--/*]',
        N'SELECT N'';--/*''''x'' AS [id;--/*]; -- tail', 0, NULL),
    (N'CTE delimiter after leading comment', 'G', N'[id] int',
        N'-- comment' + NCHAR(10) + N';WITH p AS (SELECT 1 AS id) SELECT id FROM p;', 0, NULL),
    (N'CTE delimiters around nested comments', 'G', N'[id] int',
        N'/* outer /* nested */ tail */ ;WITH p AS (SELECT 1 AS id) SELECT id FROM p; -- tail', 0, NULL),
    (N'quoted identifier comment tokens', 'G', N'[semi;]]--/*] int',
        N'SELECT 1 AS [semi;]]--/*]; /* tail */', 0, NULL),
    (N'nested JSON key is byte exact', 'J', N'[{"x":{"id":1}}]', N'[{"x":{"ID":1}}]', 0, NULL),
    (N'nested JSON value is raw text', 'J', N'[{"x":{"value":"a"}}]', N'[{"x":{"value":"A"}}]', 0, NULL),
    (N'nested JSON order is raw text', 'J', N'[{"x":{"a":1,"b":2}}]', N'[{"x":{"b":2,"a":1}}]', 0, NULL),
    (N'JSON values retain case collation', 'D', N'SELECT N''alpha'' AS value', N'SELECT N''ALPHA'' AS value',
        CASE WHEN N'alpha' = N'ALPHA' THEN 0 ELSE 70001 END, NULL),
    (N'fullwidth semicolon is not a terminator', 'D', N'SELECT 1 AS value' + NCHAR(65307), N'SELECT 1 AS value', 102, N'%' + NCHAR(65307) + N'%'),
    (N'JSON values retain padding semantics', 'D', N'SELECT N''x'' AS value', N'SELECT N''x '' AS value', 0, NULL),
    (N'padded JSON property is distinct', 'N', N'[{"id":7}]', N'[{"id ":7}]', 0, NULL),
    (N'NUL JSON property suffix is distinct', 'N', N'[{"id":7}]', N'[{"id\u0000":7}]', 0, NULL),
    (N'equal NULLs', 'D', N'SELECT CAST(NULL AS int) AS value', N'SELECT CAST(NULL AS int) AS value', 0, NULL),
    (N'trailing semicolon', 'D', N' SELECT 1 AS value; ', N'SELECT 1 AS value', 0, NULL),
    (N'line comment', 'D', N'SELECT 1 AS value -- comment', N'SELECT 1 AS value', 0, NULL),
    (N'different values', 'D', N'SELECT 1 AS value', N'SELECT 2 AS value', 70001, N'%Unit-test fail: different values%'),
    (N'different row counts', 'D', N'SELECT 1 AS value',
        N'SELECT 1 AS value FROM sys.objects WHERE object_id IN (OBJECT_ID(N''test.run''), OBJECT_ID(N''test.clear_registrations''))', 70001, N'%Unit-test fail:%'),
    (N'row ordering', 'D', N'SELECT object_id FROM sys.objects ORDER BY object_id',
        N'SELECT object_id FROM sys.objects ORDER BY object_id DESC', 70001, N'%Unit-test fail:%'),
    (N'row association', 'D', N'SELECT id, value FROM (VALUES (1, N''a''), (2, N''b'')) v(id, value) ORDER BY id',
        N'SELECT id, value FROM (VALUES (1, N''b''), (2, N''a'')) v(id, value) ORDER BY id', 70001, N'%Unit-test fail:%'),
    (N'NULL versus absent property', 'D', N'SELECT 1 AS id, CAST(NULL AS int) AS value', N'SELECT 1 AS id', 70001, N'%Unit-test fail:%'),
    (N'NULL versus value', 'D', N'SELECT CAST(NULL AS int) AS value', N'SELECT 0 AS value', 70001, N'%Unit-test fail:%'),
    (N'empty versus nonempty data', 'D', N'SELECT 1 AS value WHERE 1 = 0', N'SELECT 1 AS value', 70001, N'%Unit-test fail:%'),
    (N'JSON number versus string', 'D', N'SELECT 1 AS value', N'SELECT N''1'' AS value', 70001, N'%Unit-test fail:%'),
    (N'expected NULL query', 'D', NULL, N'SELECT 1 AS value', 70001, N'%expected query must not be NULL or empty.%'),
    (N'expected empty query', 'D', N'', N'SELECT 1 AS value', 70001, N'%expected query must not be NULL or empty.%'),
    (N'expected form feed query', 'D', NCHAR(12), N'SELECT 1 AS value', 70001, N'%expected query must not be NULL or empty.%'),
    (N'expected Unicode whitespace query', 'D', NCHAR(0) + NCHAR(133) + NCHAR(160) + NCHAR(8203), N'SELECT 1 AS value', 70001, N'%expected query must not be NULL or empty.%'),
    (N'expected semicolon only', 'D', N';', N'SELECT 1 AS value', 70001, N'%expected query must not be NULL or empty.%'),
    (N'actual NULL query', 'D', N'SELECT 1 AS value', NULL, 70001, N'%actual query must not be NULL or empty.%'),
    (N'actual empty query', 'D', N'SELECT 1 AS value', N'', 70001, N'%actual query must not be NULL or empty.%'),
    (N'actual form feed query', 'D', N'SELECT 1 AS value', NCHAR(12), 70001, N'%actual query must not be NULL or empty.%'),
    (N'actual semicolon only', 'D', N'SELECT 1 AS value', N';', 70001, N'%actual query must not be NULL or empty.%'),
    (N'validate inputs before execution', 'D', N'SELECT ttest_missing_column FROM sys.objects', NULL, 70001, N'%actual query must not be NULL or empty.%'),
    (N'expected query error propagates', 'D', N'SELECT ttest_missing_column FROM sys.objects', N'SELECT 1 AS value', 207, N'%ttest_missing_column%'),
    (N'actual query error propagates', 'D', N'SELECT 1 AS value', N'SELECT ttest_missing_column FROM sys.objects', 207, N'%ttest_missing_column%'),
    (N'data conversion error propagates', 'D', N'SELECT 1 AS value', N'SELECT CONVERT(int, N''not an integer'') AS value', 245, N'%not an integer%'),
    (N'empty versus populated schema', 'Q', N'SELECT 1 AS id WHERE 1 = 0', N'SELECT 99 AS id', 0, NULL),
    (N'schema does not execute values', 'Q', N'SELECT 1 AS id', N'SELECT CONVERT(int, N''not an integer'') AS id', 0, NULL),
    (N'column order', 'Q', N'SELECT 1 AS id, N''a'' AS value', N'SELECT N''a'' AS value, 1 AS id', 70001, N'%schema%'),
    (N'column name case', 'Q', N'SELECT 1 AS id', N'SELECT 1 AS ID', 70001, N'%schema%'),
    (N'column count', 'Q', N'SELECT 1 AS id', N'SELECT 1 AS id, 2 AS extra', 70001, N'%schema%'),
    (N'base SQL type', 'Q', N'SELECT CAST(1 AS int) AS id', N'SELECT CAST(1 AS bigint) AS id', 70001, N'%schema%'),
    (N'varchar length', 'Q', N'SELECT CAST(NULL AS varchar(7)) AS value', N'SELECT CAST(NULL AS varchar(8)) AS value', 70001, N'%schema%'),
    (N'nvarchar length', 'Q', N'SELECT CAST(NULL AS nvarchar(7)) AS value', N'SELECT CAST(NULL AS nvarchar(8)) AS value', 70001, N'%schema%'),
    (N'MAX length', 'Q', N'SELECT CAST(NULL AS varchar(max)) AS value', N'SELECT CAST(NULL AS varchar(8000)) AS value', 70001, N'%schema%'),
    (N'decimal precision', 'Q', N'SELECT CAST(NULL AS decimal(18,2)) AS value', N'SELECT CAST(NULL AS decimal(19,2)) AS value', 70001, N'%schema%'),
    (N'decimal scale', 'Q', N'SELECT CAST(NULL AS decimal(18,2)) AS value', N'SELECT CAST(NULL AS decimal(18,3)) AS value', 70001, N'%schema%'),
    (N'temporal scale', 'Q', N'SELECT CAST(NULL AS datetime2(3)) AS value', N'SELECT CAST(NULL AS datetime2(7)) AS value', 70001, N'%schema%'),
    (N'expected NULL schema query', 'Q', NULL, N'SELECT 1 AS id', 70001, N'%expected query: query must not be NULL or empty.%'),
    (N'actual NULL schema query', 'Q', N'SELECT 1 AS id', NULL, 70001, N'%actual query: query must not be NULL or empty.%'),
    (N'expected schema query error', 'Q', N'SELECT ttest_missing_column FROM sys.objects', N'SELECT 1 AS id', 207, N'%ttest_missing_column%'),
    (N'actual schema query error', 'Q', N'SELECT 1 AS id', N'SELECT ttest_missing_column FROM sys.objects', 207, N'%ttest_missing_column%'),
    (N'explicit signature', 'S', N'[id] int, [text] nvarchar(7)', N'SELECT 1 AS id, CAST(NULL AS nvarchar(7)) AS text', 0, NULL),
    (N'explicit signature is exact', 'S', N'[id] int ', N'SELECT 1 AS id', 70001, N'%schema%'),
    (N'explicit signature rejects trailing NUL', 'S', N'[id] int' + NCHAR(0), N'SELECT 1 AS id', 70001, N'%schema%'),
    (N'NULL signature', 'S', NULL, N'SELECT 1 AS id', 70001, N'%expected schema must not be NULL or empty.%'),
    (N'empty signature', 'S', N'', N'SELECT 1 AS id', 70001, N'%expected schema must not be NULL or empty.%'),
    (N'SQL whitespace signature', 'S', NCHAR(0) + NCHAR(11) + NCHAR(12) + NCHAR(160), N'SELECT 1 AS id', 70001, N'%expected schema must not be NULL or empty.%'),
    (N'explicit schema actual NULL', 'S', N'[id] int', NULL, 70001, N'%actual query: query must not be NULL or empty.%'),
    (N'metadata output', 'G', N'[id] int', N'SELECT 1 AS id', 0, NULL),
    (N'unqualified metadata object', 'G', NULL, N'SELECT * FROM _assert_table_expected', 70001, N'%schema-qualified%'),
    (N'qualified dbo metadata object', 'G', N'[id] int', N'SELECT * FROM dbo._assert_table_expected', 0, NULL),
    (N'qualified test metadata object', 'G', N'[id] int, [odd]]name] nvarchar(20)', N'SELECT * FROM test._assert_table_expected', 0, NULL),
    (N'unqualified CTE base object', 'G', NULL, N'WITH p AS (SELECT * FROM _assert_table_expected) SELECT * FROM p', 70001, N'%schema-qualified%'),
    (N'qualified CTE base object', 'G', N'[id] int', N'WITH p AS (SELECT * FROM dbo._assert_table_expected) SELECT * FROM p', 0, NULL),
    (N'unqualified expected schema object', 'Q', N'SELECT * FROM _assert_table_expected', N'SELECT 1 AS id', 70001, N'%expected query%schema-qualified%'),
    (N'unqualified actual schema object', 'Q', N'SELECT 1 AS id', N'SELECT * FROM _assert_table_expected', 70001, N'%actual query%schema-qualified%'),
    (N'unqualified metadata under XACT_ABORT', 'H', NULL, N'SELECT * FROM _assert_table_expected', 70001, N'%schema-qualified%'),
    (N'quoted column name', 'G', N'[odd]]name] int', N'SELECT 1 AS [odd]]name]', 0, NULL),
    (N'CTE signature', 'G', N'[id] int', N';WITH p AS (SELECT 1 AS id) SELECT id FROM p;', 0, NULL),
    (N'UNION signature', 'G', N'[id] int', N'SELECT 1 AS id UNION ALL SELECT 2 AS id', 0, NULL),
    (N'metadata NULL query', 'G', NULL, NULL, 70001, N'%query must not be NULL or empty.%'),
    (N'metadata empty query', 'G', NULL, N'', 70001, N'%query must not be NULL or empty.%'),
    (N'metadata SQL whitespace', 'G', NULL, NCHAR(0) + NCHAR(11) + NCHAR(12) + NCHAR(133) + NCHAR(8203), 70001, N'%query must not be NULL or empty.%'),
    (N'metadata semicolon only', 'G', NULL, N';', 70001, N'%query must not be NULL or empty.%'),
    (N'invalid SQL cleanup', 'G', NULL, N'SELECT FROM sys.objects', 156, N'%FROM%'),
    (N'duplicate column cleanup', 'G', NULL, N'SELECT 1 AS id, 2 AS id', 4506, N'%id%'),
    (N'view ORDER BY restrictions', 'G', NULL, N'SELECT object_id FROM sys.objects ORDER BY object_id', 1033, N'%ORDER BY%');

INSERT @cases (name, api, expected, actual, error_number, error_pattern) VALUES
    (N'literal discovery punctuation', 'D',
        N'SELECT N''dbo'' AS tested_object_schema_name, N''' + @punct_table_name
            + N''' AS tested_object_name, N''literal'' AS tested_action',
        N'SELECT tested_object_schema_name, tested_object_name, tested_action FROM test.test WHERE OBJECT_ID(test_proc_full_name) = OBJECT_ID(N'''
            + @punct_proc + N''')', 0, NULL);

INSERT @cases (name, api, expected, actual, error_number, error_pattern) VALUES
    (N'expected whitespace', 'D', @whitespace, N'SELECT 1 AS id', 70001, N'%expected query must not be NULL or empty.%'),
    (N'actual whitespace', 'D', N'SELECT 1 AS id', @whitespace, 70001, N'%actual query must not be NULL or empty.%'),
    (N'whitespace signature', 'S', @whitespace, N'SELECT 1 AS id', 70001, N'%expected schema must not be NULL or empty.%'),
    (N'metadata whitespace', 'G', NULL, @whitespace, 70001, N'%query must not be NULL or empty.%'),
    (N'query whitespace and semicolons', 'G', N'[id] int', @whitespace + N';SELECT 1 AS id;' + @whitespace, 0, NULL);

SET @long_query = N'SELECT REPLICATE(CAST(N''x'' AS nvarchar(max)), 6000) AS value';
INSERT @cases (name, api, expected, actual, error_number, error_pattern) VALUES
    (N'long equal data', 'D', @long_query, @long_query, 0, NULL),
    (N'long data tail mismatch', 'D', @long_query,
        N'SELECT REPLICATE(CAST(N''x'' AS nvarchar(max)), 6000) + N''y'' AS value', 70001, N'%expected:%bytes%but was :%y%bytes%'),
    (N'all formatted SQL types', 'G',
        N'[v] varchar(7), [vmax] varchar(max), [c] char(3), [b] binary(2), [vb] varbinary(8), [vbmax] varbinary(max), '
        + N'[n] nvarchar(7), [nmax] nvarchar(max), [nc] nchar(3), [amount] decimal(18,2), [quantity] numeric(12,4), '
        + N'[stamp] datetime2(3), [zone] datetimeoffset(5), [clock] time(7)',
        N'SELECT CAST(NULL AS varchar(7)) AS v, CAST(NULL AS varchar(max)) AS vmax,
            CAST(NULL AS char(3)) AS c, CAST(NULL AS binary(2)) AS b,
            CAST(NULL AS varbinary(8)) AS vb, CAST(NULL AS varbinary(max)) AS vbmax,
            CAST(NULL AS nvarchar(7)) AS n, CAST(NULL AS nvarchar(max)) AS nmax,
            CAST(NULL AS nchar(3)) AS nc, CAST(NULL AS decimal(18,2)) AS amount,
            CAST(NULL AS numeric(12,4)) AS quantity, CAST(NULL AS datetime2(3)) AS stamp,
            CAST(NULL AS datetimeoffset(5)) AS zone, CAST(NULL AS time(7)) AS clock', 0, NULL);

-- N: not equal, L: LIKE, O/X: object exists/absent, E: empty table, T: table equality.
INSERT @cases (name, api, expected, actual, error_number, error_pattern) VALUES
    (N'not equal values', 'N', N'1', N'2', 0, NULL),
    (N'not equal NULL versus value', 'N', NULL, N'1', 0, NULL),
    (N'not equal rejects equal values', 'N', N'a', N'a', 70001, N'%must differ%'),
    (N'not equal rejects equal NULLs', 'N', NULL, NULL, 70001, N'%must differ%'),
    (N'not equal reuses numeric comparison', 'N', N'01', N'1', 70001, N'%must differ%'),
    (N'not equal reuses JSON comparison', 'N', N'{"a":1,"b":2}', N'{"b":2,"a":1}', 70001, N'%must differ%'),
    (N'LIKE wildcards', 'L', N'h_llo%', N'hello world', 0, NULL),
    (N'LIKE literal wildcards', 'L', N'[%][_][[]', N'%_[', 0, NULL),
    (N'LIKE equal NULLs', 'L', NULL, NULL, 0, NULL),
    (N'LIKE NULL pattern mismatch', 'L', NULL, N'a', 70001, N'%LIKE pattern%'),
    (N'LIKE NULL value mismatch', 'L', N'%', NULL, 70001, N'%LIKE pattern%'),
    (N'LIKE ordinary mismatch', 'L', N'a%', N'bbb', 70001, N'%LIKE pattern%'),
    (N'object procedure exists', 'O', NULL, N'test.run', 0, NULL),
    (N'object quoted name exists', 'O', NULL, N'[test].[run]', 0, NULL),
    (N'object temp table exists', 'O', NULL, N'[#assert_expected]', 0, NULL),
    (N'object qualified temp table exists', 'O', NULL, N'tempdb..#assert_expected', 0, NULL),
    (N'object temp in wrong database fails', 'O', NULL, N'no_such_assertion_database..#assert_expected', 70001, N'%must exist%'),
    (N'object missing fails', 'O', NULL, N'test.no_such_assertion_object', 70001, N'%must exist%'),
    (N'object NULL fails', 'O', NULL, NULL, 70001, N'%must exist%'),
    (N'absent object passes', 'X', NULL, N'test.no_such_assertion_object', 0, NULL),
    (N'existing object fails absent check', 'X', NULL, N'test.run', 70001, N'%must not exist%'),
    (N'existing temp fails absent check', 'X', NULL, N'#assert_expected', 70001, N'%must not exist%'),
    (N'existing qualified temp fails absent check', 'X', NULL, N'tempdb..#assert_expected', 70001, N'%must not exist%'),
    (N'temp in wrong database is absent', 'X', NULL, N'no_such_assertion_database..#assert_expected', 0, NULL),
    (N'absent object NULL rejected', 'X', NULL, NULL, 70001, N'%object name must not%'),
    (N'absent object empty rejected', 'X', NULL, N' ', 70001, N'%object name must not%'),
    (N'absent object invalid base rejected', 'X', NULL, N'[dbo].[]', 70001, N'%object name must not%'),
    (N'empty table passes', 'E', NULL, N'#assert_empty', 0, NULL),
    (N'empty table allows non-groupable type', 'E', NULL, N'#assert_xml', 0, NULL),
    (N'nonempty table fails', 'E', NULL, N'#assert_actual', 70001, N'%must be empty%'),
    (N'nonempty view fails', 'E', NULL, N'test.test', 70001, N'%must be empty%'),
    (N'empty check missing table', 'E', NULL, N'test.no_such_assertion_table', 70001, N'%visible user table/view%'),
    (N'empty check NULL table', 'E', NULL, NULL, 70001, N'%visible user table/view%'),
    (N'empty check rejects procedure', 'E', NULL, N'test.run', 70001, N'%visible user table/view%'),
    (N'empty check rejects system view', 'E', NULL, N'sys.objects', 70001, N'%visible user table/view%'),
    (N'table equal duplicate bags', 'T', N'#assert_expected', N'#assert_actual', 0, NULL),
    (N'table duplicate distribution differs', 'T', N'#assert_expected', N'#assert_duplicates', 70001, N'%duplicate counts%'),
    (N'table values differ including NULL', 'T', N'#assert_expected', N'#assert_values', 70001, N'%duplicate counts%'),
    (N'table missing rows', 'T', N'#assert_expected', N'#assert_empty', 70001, N'%duplicate counts%'),
    (N'table extra actual rows', 'T', N'#assert_empty', N'#assert_actual', 70001, N'%duplicate counts%'),
    (N'table empty bags match', 'T', N'#assert_empty', N'#assert_empty', 0, NULL),
    (N'table column order differs', 'T', N'#assert_expected', N'#assert_schema', 70001, N'%column names, order and types%'),
    (N'table base type differs', 'T', N'#assert_expected', N'#assert_type', 70001, N'%column names, order and types%'),
    (N'table column length differs', 'T', N'#assert_expected', N'#assert_length', 70001, N'%column names, order and types%'),
    (N'table same-type column name differs', 'T', N'test._assert_table_actual', N'#assert_length', 70001, N'%column names, order and types%'),
    (N'table NULL expected name', 'T', NULL, N'#assert_actual', 70001, N'%visible user table/view%'),
    (N'table NULL actual name', 'T', N'#assert_expected', NULL, 70001, N'%visible user table/view%'),
    (N'table long mixed-type rows equal', 'T', N'#assert_edge_expected', N'#assert_edge_actual', 0, NULL),
    (N'table preserves Unicode across code pages', 'T', N'#assert_edge_expected', N'#assert_edge_encoding', 70001, N'%duplicate counts%'),
    (N'table binary trailing zero differs', 'T', N'#assert_edge_expected', N'#assert_edge_binary', 70001, N'%duplicate counts%'),
    (N'table time zone offset differs', 'T', N'#assert_edge_expected', N'#assert_edge_offset', 70001, N'%duplicate counts%'),
    (N'table long value tail differs', 'T', N'#assert_edge_expected', N'#assert_edge_long', 70001, N'%duplicate counts%'),
    (N'table wide fixed-width view matches', 'T', N'test._assert_wide_expected_view', N'test._assert_wide_actual_view', 0, NULL),
    (N'table wide binary tail differs', 'T', N'test._assert_wide_expected_view', N'test._assert_wide_different_view', 70001, N'%duplicate counts%'),
    (N'table unsupported type rejected', 'T', N'#assert_xml', N'#assert_xml', 70001, N'%supported groupable%'),
    (N'table actual variant type rejected', 'T', N'#assert_empty', N'#assert_variant', 70001, N'%supported groupable%'),
    (N'table metadata view compares', 'T', N'test.test', N'[test].[test]', 0, NULL),
    (N'table regular rows compare', 'T', N'test._assert_table_expected', N'[test].[_assert_table_actual]', 0, NULL),
    (N'table mixed regular and temp metadata', 'T', N'test._assert_table_expected', N'#assert_regular_copy', 0, NULL),
    (N'table regular duplicate counts differ', 'T', N'test._assert_table_expected', N'test._assert_table_different', 70001, N'%duplicate counts%'),
    (N'table rejects non-table object', 'T', N'test.run', N'#assert_expected', 70001, N'%visible user table/view%'),
    (N'table rejects system view', 'T', N'sys.objects', N'sys.objects', 70001, N'%visible user table/view%'),
    (N'table rejects cross-database name', 'T', N'master.sys.objects', N'#assert_expected', 70001, N'%visible user table/view%'),
    (N'table rejects SQL text as name', 'T', N'#assert_expected; DROP TABLE #assert_actual;', N'#assert_actual', 70001, N'%visible user table/view%');

SET @max_pattern = REPLICATE(CONVERT(nvarchar(max), N'x'), 4000);
SET @invalid_name = REPLICATE(CONVERT(nvarchar(max), N's'), 129) + N'.#assert_expected';
SET @long_pattern = REPLICATE(CONVERT(nvarchar(max), N'x'), 3999) + N'a';
SET @long_actual = REPLICATE(CONVERT(nvarchar(max), N'x'), 3999) + N'b';
SET @unicode_pattern = N'q' + REPLICATE(CONVERT(nvarchar(max), @emoji), 700) + N'a';
SET @unicode_actual = N'q' + REPLICATE(CONVERT(nvarchar(max), @emoji), 700) + N'b';
SET @short_emoji_value = REPLICATE(CONVERT(nvarchar(max), @emoji), 101);
INSERT @cases (name, api, expected, actual, error_number, error_pattern) VALUES
    (N'LIKE maximum pattern', 'L', @max_pattern, @max_pattern, 0, NULL),
    (N'LIKE oversized pattern rejected', 'L', @max_pattern + N'x', @max_pattern, 70001, N'%8000 bytes%'),
    (N'object overlength qualifier rejected', 'O', NULL, @invalid_name, 70001, N'%must exist%'),
    (N'absent object overlength qualifier rejected', 'X', NULL, @invalid_name, 70001, N'%object name must not%'),
    (N'empty table overlength qualifier rejected', 'E', NULL, @invalid_name, 70001, N'%visible user table/view%'),
    (N'object fullwidth hash is permanent', 'O', NULL, @width_name, 0, NULL),
    (N'fullwidth hash permanent object is present', 'X', NULL, @width_name, 70001, N'%must not exist%'),
    (N'empty fullwidth hash permanent table', 'E', NULL, @width_name, 0, NULL),
    (N'table fullwidth hash is permanent', 'T', @width_name, @width_qualified, 0, NULL),
    (N'LIKE long mismatch previews', 'L', @long_pattern, @long_actual, 70001,
        N'%a> (bytes 8000); actual <%b> (bytes 8000)%'),
    (N'LIKE Unicode preview boundaries', 'L', @unicode_pattern, @unicode_actual, 70001,
        N'%' + @emoji + N'a> (bytes 2804); actual <%' + @emoji + N'b> (bytes 2804)%'),
    (N'LIKE pattern preview does not overlap', 'L', @short_emoji_value, N'x', 70001,
        N'%LIKE pattern <' + @short_emoji_value + N'> (bytes 404); actual <x>%'),
    (N'LIKE actual preview does not overlap', 'L', N'x', @short_emoji_value, 70001,
        N'%LIKE pattern <x> (bytes 2); actual <' + @short_emoji_value + N'> (bytes 404)%'),
    (N'LIKE long caller context', 'L', N'a', N'b', 70001, N'%Caller:%LIKE pattern <a>%actual <b>%'),
    (N'LIKE oversized pattern long context', 'L', @max_pattern + N'x', N'x', 70001,
        N'%Caller:%LIKE pattern must not exceed 8000 bytes.%');

UPDATE @cases SET expected_diagnostic = CONVERT(nvarchar(max), N'Unit-test fail: ') + name
    + N': LIKE pattern <' + REPLICATE(N'x', 100) + N'...' + REPLICATE(N'x', 99)
    + N'a> (bytes 8000); actual <' + REPLICATE(N'x', 100) + N'...' + REPLICATE(N'x', 99)
    + N'b> (bytes 8000)'
WHERE name = N'LIKE long mismatch previews';
UPDATE @cases SET expected_diagnostic = CONVERT(nvarchar(max), N'Unit-test fail: ') + name
    + N': LIKE pattern <q' + REPLICATE(CONVERT(nvarchar(max), @emoji), 99)
    + N'...' + REPLICATE(CONVERT(nvarchar(max), @emoji), 99) + N'a> (bytes 2804); actual <q'
    + REPLICATE(CONVERT(nvarchar(max), @emoji), 99)
    + N'...' + REPLICATE(CONVERT(nvarchar(max), @emoji), 99) + N'b> (bytes 2804)'
WHERE name = N'LIKE Unicode preview boundaries';
UPDATE @cases SET message = N'Caller:' + REPLICATE(CONVERT(nvarchar(max), @emoji), 1500),
    expected_diagnostic = N'Unit-test fail: Caller:' + REPLICATE(CONVERT(nvarchar(max), @emoji), 193)
        + N': LIKE pattern <a> (bytes 2); actual <b> (bytes 2)'
WHERE name = N'LIKE long caller context';
UPDATE @cases SET message = N'Caller:' + REPLICATE(CONVERT(nvarchar(max), @emoji), 1500),
    expected_diagnostic = N'Unit-test fail: Caller:' + REPLICATE(CONVERT(nvarchar(max), @emoji), 193)
        + N': LIKE pattern must not exceed 8000 bytes.'
WHERE name = N'LIKE oversized pattern long context';

INSERT @cases (name, api, expected, actual, tolerance, error_number, error_pattern) VALUES
    (N'FLOAT rounded-down difference', 'F', N'1.0000000000000002E0', N'2E-16', 1, 70001, N'%Unit-test fail:%'),
    (N'FLOAT rounded-down reverse', 'F', N'2E-16', N'1.0000000000000002E0', 1, 70001, N'%Unit-test fail:%'),
    (N'FLOAT rounded-down negative', 'F', N'-1.0000000000000002E0', N'-2E-16', 1, 70001, N'%Unit-test fail:%'),
    (N'FLOAT exact adjacent boundary', 'F', N'1.0000000000000002E0', N'2.2204460492503131E-16', 1, 0, NULL);
INSERT @cases (name, api, actual, error_number, error_pattern) VALUES
    (N'error LIKE exact byte limit', 'A', REPLICATE(CONVERT(nvarchar(max), N'%'), 4000), 0, NULL),
    (N'error LIKE oversized pattern', 'A', REPLICATE(CONVERT(nvarchar(max), N'%'), 4000) + N'z', 70001, N'%must not exceed 8000 bytes%');

INSERT @cases (name, api, expected, error_number, expected_diagnostic) VALUES
    (N'fail NULL message', 'B', NULL, 70001, N'Unit-test fail: <<No error>>'),
    (N'fail empty message', 'B', N'', 70001, N'Unit-test fail: <<No error>>'),
    (N'fail literal percent and Unicode', 'B', N'100% ' + NCHAR(233), 70001,
        N'Unit-test fail: <<No error>>: 100% ' + NCHAR(233)),
    (N'fail bounded percent message', 'B', REPLICATE(CONVERT(nvarchar(max), N'%'), 1001), 70001,
        N'Unit-test fail: <<No error>>: ' + REPLICATE(CONVERT(nvarchar(max), N'%'), 1000));
INSERT @cases (name, api, expected, actual, error_number, error_pattern, expected_diagnostic) VALUES
    (N'custom sentinel without filters', 'R', N'The operation should fail', NULL, 70001,
        N'%Expected a caught error; none was caught.%The operation should fail%',
        N'Unit-test fail: custom sentinel without filters. Expected a caught error; none was caught. Unit-test fail: <<No error>>: The operation should fail'),
    (N'custom sentinel with matching filters', 'R', N'The operation should fail', N'filters', 70001,
        N'%Expected a caught error; none was caught.%The operation should fail%',
        N'Unit-test fail: custom sentinel with matching filters. Expected a caught error; none was caught. Unit-test fail: <<No error>>: The operation should fail');

SET @count = (SELECT COUNT(*) FROM @cases);
WHILE @i <= @count
BEGIN
    -- Arrange
    SELECT @name = name, @api = api, @expected = expected, @actual = actual,
        @expected_error = error_number, @expected_pattern = error_pattern,
        @call_message = COALESCE(message, name), @expected_diagnostic = expected_diagnostic, @tolerance = tolerance
    FROM @cases WHERE id = @i;
    SELECT @error = 0, @error_state = NULL, @error_message = NULL, @schema = N'stale output';
    DELETE @probes;
    INSERT @probes
        SELECT object_id FROM sys.views
        WHERE schema_id = SCHEMA_ID(N'test') AND name LIKE N'[_]query[_]schema[_]%';

    -- Act
    BEGIN TRY
        IF @api = 'D' EXEC test.assert_resultset_equals @name, @expected, @actual;
        ELSE IF @api = 'Q' EXEC test.assert_query_schemas_equal @name, @expected, @actual;
        ELSE IF @api = 'S' EXEC test.assert_schema_signature @name, @expected, @actual;
        ELSE IF @api = 'G' EXEC test.get_query_schema @name, @actual, @schema OUTPUT;
        ELSE IF @api = 'H'
        BEGIN
            SET XACT_ABORT ON;
            BEGIN TRAN;
            EXEC test.get_query_schema @name, @actual, @schema OUTPUT;
        END;
        ELSE IF @api = 'N' EXEC test.assert_not_equals @name, @expected, @actual;
        ELSE IF @api = 'J'
        BEGIN
            DECLARE @json_equal bit = test.is_json_equal(@expected, @actual);
            EXEC test.assert_equals @name, 0, @json_equal;
        END;
        ELSE IF @api = 'F'
        BEGIN
            SELECT @float_expected = CONVERT(float, @expected), @float_actual = CONVERT(float, @actual);
            EXEC test.assert_float_equals @name, @float_expected, @float_actual, @tolerance;
        END;
        ELSE IF @api = 'A'
        BEGIN
            BEGIN TRY
                THROW 51024, 'Caught error pattern control', 1;
            END TRY
            BEGIN CATCH
                EXEC test.assert_error @name, 51024, @actual, 1;
            END CATCH;
        END;
        ELSE IF @api = 'B' EXEC test.fail @expected;
        ELSE IF @api = 'R'
        BEGIN
            BEGIN TRY
                EXEC test.fail @expected;
            END TRY
            BEGIN CATCH
                IF @actual = N'filters' EXEC test.assert_error @name, 70001, N'%The operation should fail%', 1;
                ELSE EXEC test.assert_error @name;
            END CATCH;
        END;
        ELSE IF @api = 'L' EXEC test.assert_like @call_message, @expected, @actual;
        ELSE IF @api = 'O' EXEC test.assert_object_exists @name, @actual;
        ELSE IF @api = 'X' EXEC test.assert_object_does_not_exist @name, @actual;
        ELSE IF @api = 'E' EXEC test.assert_empty_table @name, @actual;
        ELSE IF @api = 'T' EXEC test.assert_equals_table @name, @expected, @actual;
    END TRY
    BEGIN CATCH
        SELECT @error = ERROR_NUMBER(), @error_state = ERROR_STATE(), @error_message = ERROR_MESSAGE();
    END CATCH;
    IF @api = 'H'
    BEGIN
        SET @probe_leaked = IIF(EXISTS (
            SELECT object_id FROM sys.views
            WHERE schema_id = SCHEMA_ID(N'test') AND name LIKE N'[_]query[_]schema[_]%'
            EXCEPT SELECT object_id FROM @probes), 1, 0);
        IF @@TRANCOUNT > 0 ROLLBACK;
        SET XACT_ABORT OFF;
    END;

    -- Assert
    IF @error <> @expected_error OR (@api = 'H' AND @probe_leaked = 1) OR
        (@api = 'B' AND (@error_state <> 1 OR CONVERT(varbinary(max), @error_message)
            <> CONVERT(varbinary(max), @expected_diagnostic))) OR
        (@expected_pattern IS NOT NULL AND COALESCE(@error_message, N'') NOT LIKE @expected_pattern)
        OR (@api = 'G' AND @expected_error = 0 AND
            (@schema IS NULL OR CONVERT(varbinary(max), @schema) <> CONVERT(varbinary(max), @expected)))
        OR (@expected_diagnostic IS NOT NULL AND CONVERT(varbinary(max),
            LEFT(COALESCE(@error_message, N'') COLLATE Latin1_General_100_CI_AS_KS_WS_SC_UTF8,
                LEN(@expected_diagnostic COLLATE Latin1_General_100_CI_AS_KS_WS_SC_UTF8)))
            <> CONVERT(varbinary(max), @expected_diagnostic))
    BEGIN
        SET @failure = CONCAT(N'Assertion case failed: ', @name, N'; expected error ', @expected_error,
            N', got ', @error, N'; ', @error_message, N'; schema: ', @schema);
        THROW 51091, @failure, 1;
    END;
    IF @name = N'LIKE Unicode preview boundaries'
    BEGIN
        SET @preview_marker = CHARINDEX(N'...', @error_message);
        WHILE @preview_marker > 0
        BEGIN
            IF UNICODE(SUBSTRING(@error_message, @preview_marker - 1, 1)) BETWEEN 55296 AND 56319
                OR UNICODE(SUBSTRING(@error_message, @preview_marker + 3, 1)) BETWEEN 56320 AND 57343
                THROW 51091, 'Assertion case failed: LIKE preview split a surrogate pair.', 1;
            SET @preview_marker = CHARINDEX(N'...', @error_message, @preview_marker + 3);
        END;
    END;
    IF EXISTS (
        SELECT object_id FROM sys.views
        WHERE schema_id = SCHEMA_ID(N'test') AND name LIKE N'[_]query[_]schema[_]%'
        EXCEPT SELECT object_id FROM @probes)
        OR EXISTS (
        SELECT object_id FROM @probes
        EXCEPT SELECT object_id FROM sys.views
        WHERE schema_id = SCHEMA_ID(N'test') AND name LIKE N'[_]query[_]schema[_]%')
        THROW 51091, 'A schema assertion leaked or removed a probe view.', 1;
    IF @@TRANCOUNT <> 0
        THROW 51091, 'An assertion changed the caller transaction count.', 1;
    PRINT CONCAT(N'PASS: ', @name);
    SET @i += 1;
END;
DROP TABLE #assert_expected, #assert_actual, #assert_duplicates, #assert_values, #assert_empty, #assert_schema,
    #assert_xml, #assert_variant, #assert_regular_copy;
DROP TABLE #assert_type, #assert_length, #assert_edge_expected, #assert_edge_actual,
    #assert_edge_encoding, #assert_edge_binary, #assert_edge_offset, #assert_edge_long;
DROP TABLE test._assert_table_expected, test._assert_table_actual, test._assert_table_different;
DROP TABLE dbo._assert_table_expected;
SET @fixture_sql = N'DROP PROC ' + @punct_proc + N'; DROP TABLE ' + @punct_table + N';';
EXEC(@fixture_sql);
DROP VIEW test._assert_wide_expected_view, test._assert_wide_actual_view, test._assert_wide_different_view;
DROP TABLE test._assert_wide_expected, test._assert_wide_actual;
SET @fixture_sql = N'DROP TABLE ' + @width_qualified + N';';
EXEC(@fixture_sql);
PRINT CONCAT(N'ASSERTION_PASS: ', @count, N' cases; no leaked probe views.');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    IF @punct_proc_created = 1
    BEGIN
        SET @fixture_sql = N'DROP PROC IF EXISTS ' + @punct_proc + N';';
        EXEC(@fixture_sql);
    END;
    IF @punct_table_created = 1
    BEGIN
        SET @fixture_sql = N'DROP TABLE IF EXISTS ' + @punct_table + N';';
        EXEC(@fixture_sql);
    END;
    DROP TABLE IF EXISTS #assert_expected, #assert_actual, #assert_duplicates, #assert_values,
        #assert_empty, #assert_schema, #assert_xml, #assert_variant, #assert_regular_copy, #assert_type, #assert_length,
        #assert_edge_expected, #assert_edge_actual, #assert_edge_encoding,
        #assert_edge_binary, #assert_edge_offset, #assert_edge_long;
    IF @expected_created = 1 DROP TABLE IF EXISTS test._assert_table_expected;
    IF @dbo_binding_created = 1 DROP TABLE IF EXISTS dbo._assert_table_expected;
    IF @actual_created = 1 DROP TABLE IF EXISTS test._assert_table_actual;
    IF @different_created = 1 DROP TABLE IF EXISTS test._assert_table_different;
    IF @wide_expected_view_created = 1 DROP VIEW IF EXISTS test._assert_wide_expected_view;
    IF @wide_actual_view_created = 1 DROP VIEW IF EXISTS test._assert_wide_actual_view;
    IF @wide_different_view_created = 1 DROP VIEW IF EXISTS test._assert_wide_different_view;
    IF @wide_expected_created = 1 DROP TABLE IF EXISTS test._assert_wide_expected;
    IF @wide_actual_created = 1 DROP TABLE IF EXISTS test._assert_wide_actual;
    IF @width_created = 1
    BEGIN
        SET @fixture_sql = N'DROP TABLE IF EXISTS ' + @width_qualified + N';';
        EXEC(@fixture_sql);
    END;
    THROW;
END CATCH;
