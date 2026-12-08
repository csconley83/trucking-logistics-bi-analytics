/* ============================================================================
   Script:      01_data_profiling_and_cleaning.sql
   Database:    TruckingLogisticsDW
   Purpose:     Profile row counts, NULL distributions, date ranges, and 
                referential integrity (orphan keys) across all 14 tables.
============================================================================ */

USE TruckingLogisticsDW;
GO

-------------------------------------------------------------------------------
-- 1. TABLE ROW COUNTS & OVERVIEW
--    Quickly verify all 14 tables loaded completely with expected volumes.
-------------------------------------------------------------------------------
SELECT 
    t.name AS table_name,
    p.rows AS row_count,
    COUNT(c.column_id) AS column_count
FROM sys.tables t
INNER JOIN sys.partitions p 
    ON t.object_id = p.object_id AND p.index_id IN (0, 1)
INNER JOIN sys.columns c 
    ON t.object_id = c.object_id
GROUP BY t.name, p.rows
ORDER BY p.rows DESC;
GO

-------------------------------------------------------------------------------
-- 2. DYNAMIC NULL & COMPLETENESS AUDIT ACROSS ALL 14 TABLES
--    Generates a single summary table showing NULL counts and % NULL per column.
-------------------------------------------------------------------------------
DECLARE @sql NVARCHAR(MAX) = N'';

SELECT @sql += N'
SELECT 
    ''' + QUOTENAME(s.name) + '.' + QUOTENAME(t.name) + N''' AS table_name,
    ''' + c.name + N''' AS column_name,
    COUNT(*) AS total_rows,
    SUM(CASE WHEN ' + QUOTENAME(c.name) + N' IS NULL THEN 1 ELSE 0 END) AS null_count,
    CAST(100.0 * SUM(CASE WHEN ' + QUOTENAME(c.name) + N' IS NULL THEN 1 ELSE 0 END) 
         / NULLIF(COUNT(*), 0) AS DECIMAL(5,2)) AS null_pct
FROM ' + QUOTENAME(s.name) + '.' + QUOTENAME(t.name) + N'
UNION ALL'
FROM sys.tables t
INNER JOIN sys.schemas s ON t.schema_id = s.schema_id
INNER JOIN sys.columns c ON t.object_id = c.object_id;

SET @sql = LEFT(@sql, LEN(@sql) - 9) + N'
ORDER BY null_pct DESC, table_name, column_name;';

EXEC sp_executesql @sql;
GO

-------------------------------------------------------------------------------
-- 3. DATE RANGE & TEMPORAL COVERAGE AUDIT
--    Automatically detects date/timestamp columns (excluding bit flags like 
--    on_time_flag) to verify 2022-2024 span and flag unparseable dates.
-------------------------------------------------------------------------------
DECLARE @date_sql NVARCHAR(MAX) = N'';

SELECT @date_sql += N'
SELECT 
    ''' + t.name + N''' AS table_name,
    ''' + c.name + N''' AS date_column,
    MIN(TRY_CAST(CAST(' + QUOTENAME(c.name) + N' AS VARCHAR(50)) AS DATETIME2)) AS min_date,
    MAX(TRY_CAST(CAST(' + QUOTENAME(c.name) + N' AS VARCHAR(50)) AS DATETIME2)) AS max_date,
    SUM(CASE WHEN ' + QUOTENAME(c.name) + N' IS NOT NULL 
              AND TRY_CAST(CAST(' + QUOTENAME(c.name) + N' AS VARCHAR(50)) AS DATETIME2) IS NULL 
             THEN 1 ELSE 0 END) AS unparseable_dates
FROM dbo.' + QUOTENAME(t.name) + N'
UNION ALL'
FROM sys.tables t
INNER JOIN sys.columns c ON t.object_id = c.object_id
WHERE c.system_type_id <> 104  -- Exclude bit (boolean) columns like on_time_flag
  AND (
       c.name LIKE '%date%' 
    OR c.name LIKE '%time%' 
    OR c.name LIKE '%timestamp%'
    OR c.name LIKE '%month%'
  );

SET @date_sql = LEFT(@date_sql, LEN(@date_sql) - 9) + N'
ORDER BY table_name, date_column;';

EXEC sp_executesql @date_sql;
GO


-------------------------------------------------------------------------------
-- 4. REFERENTIAL INTEGRITY (ORPHAN FOREIGN KEY CHECKS)
--    Verify child fact records map cleanly to master dimension tables.
--    (Adjust key names below if your DATABASE_SCHEMA.txt uses specific ID names)
-------------------------------------------------------------------------------

-- 4A. Trips -> Loads, Drivers, Trucks, Trailers
SELECT 'trips -> loads' AS relationship, COUNT(*) AS orphan_count
FROM dbo.trips tr
LEFT JOIN dbo.loads l ON tr.load_id = l.load_id
WHERE tr.load_id IS NOT NULL AND l.load_id IS NULL

UNION ALL
SELECT 'trips -> drivers', COUNT(*)
FROM dbo.trips tr
LEFT JOIN dbo.drivers d ON tr.driver_id = d.driver_id
WHERE tr.driver_id IS NOT NULL AND d.driver_id IS NULL

UNION ALL
SELECT 'trips -> trucks', COUNT(*)
FROM dbo.trips tr
LEFT JOIN dbo.trucks tk ON tr.truck_id = tk.truck_id
WHERE tr.truck_id IS NOT NULL AND tk.truck_id IS NULL

UNION ALL
SELECT 'trips -> trailers', COUNT(*)
FROM dbo.trips tr
LEFT JOIN dbo.trailers tl ON tr.trailer_id = tl.trailer_id
WHERE tr.trailer_id IS NOT NULL AND tl.trailer_id IS NULL

-- 4B. Loads -> Customers & Routes
UNION ALL
SELECT 'loads -> customers', COUNT(*)
FROM dbo.loads l
LEFT JOIN dbo.customers c ON l.customer_id = c.customer_id
WHERE l.customer_id IS NOT NULL AND c.customer_id IS NULL

UNION ALL
SELECT 'loads -> routes', COUNT(*)
FROM dbo.loads l
LEFT JOIN dbo.routes r ON l.route_id = r.route_id
WHERE l.route_id IS NOT NULL AND r.route_id IS NULL

-- 4C. Fuel Purchases & Maintenance -> Trucks
UNION ALL
SELECT 'fuel_purchases -> trucks', COUNT(*)
FROM dbo.fuel_purchases fp
LEFT JOIN dbo.trucks tk ON fp.truck_id = tk.truck_id
WHERE fp.truck_id IS NOT NULL AND tk.truck_id IS NULL

UNION ALL
SELECT 'maintenance_records -> trucks', COUNT(*)
FROM dbo.maintenance_records mr
LEFT JOIN dbo.trucks tk ON mr.truck_id = tk.truck_id
WHERE mr.truck_id IS NOT NULL AND tk.truck_id IS NULL

-- 4D. Delivery Events & Safety Incidents -> Trips
UNION ALL
SELECT 'delivery_events -> trips', COUNT(*)
FROM dbo.delivery_events de
LEFT JOIN dbo.trips tr ON de.trip_id = tr.trip_id
WHERE de.trip_id IS NOT NULL AND tr.trip_id IS NULL

UNION ALL
SELECT 'safety_incidents -> trips', COUNT(*)
FROM dbo.safety_incidents si
LEFT JOIN dbo.trips tr ON si.trip_id = tr.trip_id
WHERE si.trip_id IS NOT NULL AND tr.trip_id IS NULL;
GO
