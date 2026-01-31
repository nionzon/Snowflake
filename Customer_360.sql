-- PRE-INIT, DO NOT RUN FOR DEMO

-- Drop the database if it already exists to ensure a clean start
-- Use with caution, as this will delete all data in the existing database.
DROP DATABASE IF EXISTS customer_com_db;

-- Create the new database
CREATE DATABASE customer_com_db;

-- Switch to the newly created database to run subsequent commands
USE customer_com_db;
ALTER SCHEMA CUSTOMER_COM_DB.PUBLIC RENAME TO STAGE_SCH;
-- Create a stage 
USE SCHEMA CUSTOMER_COM_DB.STAGE_SCH;
CREATE STAGE customer_review_stage;

-- INIT
-- Create the 'bronze' schema
CREATE SCHEMA bronze;
-- Create the 'silver' schema
CREATE SCHEMA silver;
-- Create the 'gold' schema
CREATE SCHEMA gold;

-- Create the 'customer_com_bronze' table within the 'bronze' schema
CREATE TABLE bronze.customer_com_bronze (
    com_id INTEGER IDENTITY PRIMARY KEY,
    name VARCHAR(50),
    surname VARCHAR(50),
    com_type VARCHAR(50),
    com_text VARCHAR(500),
    com_date TIMESTAMP
);

-- MANUALLY ADDING THE FILE INTO STAGE
-- COPY from stage to bronze layer
COPY INTO "CUSTOMER_COM_DB"."BRONZE"."CUSTOMER_COM_BRONZE"
FROM (
    SELECT $1, $2, $3, $4, $5, $6
    FROM '@"CUSTOMER_COM_DB"."STAGE_SCH"."CUSTOMER_REVIEW_STAGE"'
)
FILES = ('sales_interactions (1).csv')
FILE_FORMAT = (
    TYPE=CSV,
    SKIP_HEADER=1,
    FIELD_DELIMITER=',',
    TRIM_SPACE=TRUE,
    FIELD_OPTIONALLY_ENCLOSED_BY='"',
    REPLACE_INVALID_CHARACTERS=TRUE,
    DATE_FORMAT=AUTO,
    TIME_FORMAT=AUTO,
    TIMESTAMP_FORMAT=AUTO
)
ON_ERROR=ABORT_STATEMENT;
-- CHECK BRONZE TABLE
SELECT * FROM bronze.customer_com_bronze LIMIT 10;

-- Create the dimensional and fact tables within the 'silver' schema

-- Create the dimensional customer table within the 'silver' schema
CREATE TABLE silver.dim_customer (
    customer_key INTEGER IDENTITY PRIMARY KEY, -- Unique, auto-incrementing surrogate key
    customer_id VARCHAR(101) UNIQUE,         -- Natural key, e.g., CONCAT(name, ' ', surname)
    name VARCHAR(50),
    surname VARCHAR(50)
    -- You could add other columns here later, like 'first_seen_date', 'last_seen_date', etc.
);

-- Create the dimensional customer table within the 'silver' schema
CREATE TABLE silver.dim_com_type (
    com_type_key INTEGER IDENTITY PRIMARY KEY, -- Surrogate key
    com_type VARCHAR(50) UNIQUE              -- The actual communication type
);

CREATE TABLE silver.fct_com (
    com_key INTEGER PRIMARY KEY,         -- This could be the original com_id from the bronze table
    customer_key INTEGER,                -- Foreign key to silver.dim_customer
    com_type_key INTEGER,                -- Foreign key to silver.dim_com_type
    com_date TIMESTAMP,
    com_text VARCHAR(500)
);

-- CUSTOMER DIMENSION TABLE

MERGE INTO silver.dim_customer AS target
USING (
    -- This subquery finds the first message date for each unique customer
    SELECT
        name,
        surname,
        customer_id,
        
        -- DENSE_RANK() is used here to assign a unique, sequential ID without gaps.
        -- It orders the distinct names by the oldest message and then assigns the rank.
        DENSE_RANK() OVER (ORDER BY oldest_message_timestamp) AS customer_key
    FROM (
        -- This subquery runs first. It gets a unique list of full names by combining the name and surname columns.
        SELECT
            name,
            surname,
            CONCAT(name, ' ', surname) AS customer_id,
            MIN(com_date) AS oldest_message_timestamp
        FROM
            CUSTOMER_COM_DB.BRONZE.CUSTOMER_COM_BRONZE
        GROUP BY
            customer_id, name, surname
        ORDER BY
            oldest_message_timestamp
        ) AS distinct_customer
    
) AS source
ON target.customer_key = source.customer_key
WHEN NOT MATCHED THEN
    INSERT (customer_key, customer_id, name, surname)
    VALUES (source.customer_key, source.customer_id, source.name, source.surname);
-- CHECK CUSTOMER DIM
select * from CUSTOMER_COM_DB.SILVER.DIM_CUSTOMER limit 20;

-- COMMUNICATION DIM
MERGE INTO silver.dim_com_type AS target
USING (
    SELECT
        -- DENSE_RANK() is used here to assign a unique, sequential ID without gaps.
        -- It orders the distinct names by the oldest message and then assigns the rank.
        DENSE_RANK() OVER (ORDER BY com_type) AS com_type_key,
        com_type
    FROM (
        -- This subquery runs first. It gets a unique list of full names by combining the name and surname columns.
        SELECT 
            DISTINCT com_type,
            MIN(com_date) AS oldest_message_timestamp
        FROM 
            CUSTOMER_COM_DB.BRONZE.CUSTOMER_COM_BRONZE
        GROUP BY 
            com_type
        ORDER BY 
            com_type
    ) AS distinct_com_type
) AS source
ON target.com_type_key = source.com_type_key
WHEN NOT MATCHED THEN
    INSERT (com_type_key, com_type)
    VALUES (source.com_type_key, source.com_type);
-- CHECK COM DIM
select * from CUSTOMER_COM_DB.SILVER.DIM_COM_TYPE

-- FACT TABLE
MERGE INTO silver.fct_com AS target
USING (
    -- This subquery finds the first message date for each unique customer
    SELECT
        com_id as com_key,
        com_date,
        com_text
    FROM 
        CUSTOMER_COM_DB.BRONZE.CUSTOMER_COM_BRONZE
) AS source
ON target.com_key = source.com_key
WHEN NOT MATCHED THEN
    INSERT (com_key, com_date, com_text)
    VALUES (source.com_key, source.com_date, source.com_text); 
-- CHECK Fact TABLE
select * from silver.fct_com limit 10;

-- ADDING CUST AND COM KEY
UPDATE silver.fct_com AS target
SET 
    customer_key = source.customer_key,
    com_type_key = source.com_type_key
FROM (
    SELECT
        b.com_id AS com_key,
        c.customer_key,
        t.com_type_key
    FROM 
        CUSTOMER_COM_DB.BRONZE.CUSTOMER_COM_BRONZE AS b
    LEFT JOIN 
        CUSTOMER_COM_DB.SILVER.DIM_CUSTOMER AS c
        ON CONCAT(b.name, ' ', b.surname) = c.customer_id
    LEFT JOIN
        CUSTOMER_COM_DB.SILVER.DIM_COM_TYPE AS t
        ON b.com_type = t.com_type
) AS source
WHERE target.com_key = source.com_key;

-- GOLD SCHEMA
CREATE TABLE CUSTOMER_COM_DB.GOLD.FCT_COM CLONE CUSTOMER_COM_DB.SILVER.FCT_COM ;
CREATE TABLE CUSTOMER_COM_DB.GOLD.DIM_COM_TYPE CLONE CUSTOMER_COM_DB.SILVER.DIM_COM_TYPE;
CREATE TABLE CUSTOMER_COM_DB.GOLD.DIM_CUSTOMER CLONE CUSTOMER_COM_DB.SILVER.DIM_CUSTOMER;


-- Create the dimensional customer table within the 'silver' schema
CREATE TABLE gold.customer_360 (
    customer_key INTEGER IDENTITY PRIMARY KEY, -- Unique, auto-incrementing surrogate key
    customer_id VARCHAR(101) UNIQUE,         -- Natural key, e.g., CONCAT(name, ' ', surname)
    name VARCHAR(50),
    surname VARCHAR(50),
    last_interraction TIMESTAMP,
    first_interraction TIMESTAMP,
    active_cust BOOLEAN,
    satisfaction_note INTEGER,
    action_needed BOOLEAN)

--
INSERT INTO CUSTOMER_COM_DB.GOLD.CUSTOMER_360 (
    customer_key,
    customer_id,
    name,
    surname,
    last_interraction,
    first_interraction,
    active_cust)
SELECT 
    c.customer_key,
    c.customer_id,
    c.name,
    c.surname,
    MAX(f.com_date) as LAST_INTERRACTION,
    MIN(f.com_date) as FIRST_INTERRACTION,
    CASE
      WHEN DATEDIFF(day, MAX(f.com_date), CURRENT_TIMESTAMP()) > 365 THEN FALSE
      ELSE TRUE
    END AS ACTIVE_CUST
FROM CUSTOMER_COM_DB.SILVER.FCT_COM as f
LEFT JOIN CUSTOMER_COM_DB.SILVER.DIM_CUSTOMER as c
ON f.CUSTOMER_KEY=c.customer_key
GROUP BY 
    c.customer_key,
    c.customer_id, 
    c.name,         
    c.surname
ORDER BY FIRST_INTERRACTION;
--
SELECT * FROM CUSTOMER_COM_DB.GOLD.CUSTOMER_360 LIMIT 20

--
MERGE INTO CUSTOMER_COM_DB.GOLD.CUSTOMER_360 AS g
USING (
    WITH AGG_COM AS (
        SELECT
            customer_key,
            LISTAGG(com_text, '  ;  ') WITHIN GROUP (ORDER BY com_text) AS all_messages
        FROM CUSTOMER_COM_DB.SILVER.FCT_COM
        GROUP BY customer_key
    ),
    RAW_NOTES AS (
        SELECT
            customer_key,
            AI_COMPLETE(
              'claude-4-sonnet',
              'Evaluate the overall sentiment of the following customer reviews on a scale from 0 to 10. 0 = extremely negative, 5 = neutral, 10 = extremely positive. Respond only with the numeric score (no words, no explanations). ' ||
              'Reviews: ' || all_messages
            ) AS sentiment_raw
        FROM AGG_COM
    )
    SELECT
        customer_key,
        sentiment_raw,
        CASE
            WHEN REGEXP_LIKE(TRIM(sentiment_raw), '^[0-9]{1,2}$')
                 AND TRY_TO_NUMBER(TRIM(sentiment_raw)) BETWEEN 0 AND 10
            THEN TRY_TO_NUMBER(TRIM(sentiment_raw))
            ELSE NULL
        END AS sentiment_score
    FROM RAW_NOTES
) AS r
ON g.customer_key = r.customer_key
WHEN MATCHED THEN
    UPDATE SET g.satisfaction_note = r.sentiment_score;

-- Creation of a "Action needed" boolean that detect in the last communication if the sales representativ shoudl take an action with this customer

UPDATE CUSTOMER_COM_DB.GOLD.CUSTOMER_360 AS gold
SET action_needed = CASE 
    WHEN CONTAINS(UPPER(source.ai_response_text), 'TRUE') THEN 1 
    ELSE 0 
END
FROM (
    
    SELECT 
        customer_key,
        AI_COMPLETE('claude-4-sonnet',
            'You are a sales assistant. You receive the last customer interraction and have to classify if the sales have a next step to do with this customer. You can only answer with boolean : TRUE or FALSE. ' ||
            'Reviews: ' || com_text
        ) as ai_response_text
    FROM (
        
        SELECT customer_key, com_text
        FROM (
            SELECT 
                customer_key, 
                com_text, 
                com_date,
                ROW_NUMBER() OVER(PARTITION BY customer_key ORDER BY com_date DESC) as rang
            FROM CUSTOMER_COM_DB.SILVER.FCT_COM
        ) 
        WHERE rang = 1
        
    )
    
) AS source
WHERE gold.customer_key = source.customer_key;

--Overview of customer360 table
SELECT * FROM CUSTOMER_COM_DB.GOLD.CUSTOMER_360 LIMIT 20