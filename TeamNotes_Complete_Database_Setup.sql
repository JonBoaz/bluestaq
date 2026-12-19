/*
===============================================================================
TeamNotes - Complete SQL Server Database Setup
===============================================================================
Target: Microsoft SQL Server 2017 or later.
Run this complete script in SSMS, Azure Data Studio (SQL Server connection),
or sqlcmd with sufficient database creation and object permissions.
GO is a client-side batch separator. Run in autocommit mode.

This initialization script creates:
  - TeamNotes database
  - 5 application tables, 5 primary keys, 6 foreign keys, 2 unique constraints
  - 5 explicitly defined nonclustered indexes
  - 8 application stored procedures

Existing database, tables and named indexes are preserved when present.
Stored procedures are created or altered to the supplied API contract.
This is not a schema migration: existing tables must match the expected schema.
Review mismatched existing databases before running; stop and investigate
any execution errors. There is no DROP, data seeding or login provisioning.
No audit functionality is included.
===============================================================================
*/

-- 1. DATABASE
USE [master];
GO

IF DB_ID(N'TeamNotes') IS NULL
BEGIN
    EXEC(N'CREATE DATABASE [TeamNotes];');
END;
GO

USE [TeamNotes];
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- 2. TABLES AND CONSTRAINTS
-- Tables are created in foreign key dependency order.

IF OBJECT_ID(N'dbo.[User]', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.[User]
    (
        Id BIGINT IDENTITY(1,1) NOT NULL,
        Name NVARCHAR(255) NOT NULL,
        CONSTRAINT PK_User
            PRIMARY KEY (Id)
    );
END;
GO

IF OBJECT_ID(N'dbo.Note', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Note
    (
        Id BIGINT IDENTITY(1,1) NOT NULL,
        UserId BIGINT NOT NULL,
        Message NVARCHAR(MAX) NOT NULL,
        Ts DATETIME2(3) NOT NULL
            DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_Note
            PRIMARY KEY (Id),
        CONSTRAINT FK_Note_User
            FOREIGN KEY (UserId)
            REFERENCES dbo.[User](Id)
    );
END;
GO

IF OBJECT_ID(N'dbo.Channel', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Channel
    (
        Id BIGINT IDENTITY(1,1) NOT NULL,
        UserId BIGINT NOT NULL,
        Name NVARCHAR(255) NOT NULL,
        Ts DATETIME2(3) NOT NULL
            DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_Channel
            PRIMARY KEY (Id),
        CONSTRAINT FK_Channel_User
            FOREIGN KEY (UserId)
            REFERENCES dbo.[User](Id)
    );
END;
GO

IF OBJECT_ID(N'dbo.ChannelUser', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.ChannelUser
    (
        Id BIGINT IDENTITY(1,1) NOT NULL,
        ChannelId BIGINT NOT NULL,
        UserId BIGINT NOT NULL,
        Ts DATETIME2(3) NOT NULL
            DEFAULT SYSUTCDATETIME(),
        CONSTRAINT PK_ChannelUser
            PRIMARY KEY (Id),
        CONSTRAINT FK_ChannelUser_Channel
            FOREIGN KEY (ChannelId)
            REFERENCES dbo.Channel(Id),
        CONSTRAINT FK_ChannelUser_User
            FOREIGN KEY (UserId)
            REFERENCES dbo.[User](Id),
        CONSTRAINT UQ_ChannelUser
            UNIQUE (ChannelId, UserId)
    );
END;
GO

IF OBJECT_ID(N'dbo.ChannelNote', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.ChannelNote
    (
        Id BIGINT IDENTITY(1,1) NOT NULL,
        ChannelId BIGINT NOT NULL,
        NoteId BIGINT NOT NULL,
        CONSTRAINT PK_ChannelNote
            PRIMARY KEY (Id),
        CONSTRAINT FK_ChannelNote_Channel
            FOREIGN KEY (ChannelId)
            REFERENCES dbo.Channel(Id),
        CONSTRAINT FK_ChannelNote_Note
            FOREIGN KEY (NoteId)
            REFERENCES dbo.Note(Id),
        CONSTRAINT UQ_ChannelNote
            UNIQUE (ChannelId, NoteId)
    );
END;
GO

-- 3. SUPPORTING NONCLUSTERED INDEXES
-- Primary keys and unique constraints also create their own indexes.
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Note') AND name = 'IX_Note_UserId')
    CREATE INDEX IX_Note_UserId ON dbo.Note(UserId);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Note') AND name = 'IX_Note_Ts')
    CREATE INDEX IX_Note_Ts ON dbo.Note(Ts DESC);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Channel') AND name = 'IX_Channel_UserId')
    CREATE INDEX IX_Channel_UserId ON dbo.Channel(UserId);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.ChannelUser') AND name = 'IX_ChannelUser_UserId')
    CREATE INDEX IX_ChannelUser_UserId ON dbo.ChannelUser(UserId, ChannelId);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.ChannelNote') AND name = 'IX_ChannelNote_NoteId')
    CREATE INDEX IX_ChannelNote_NoteId ON dbo.ChannelNote(NoteId, ChannelId);
GO

-- 4. STORED PROCEDURES
-- Exact procedure definitions from the TeamNotes REST API project.

CREATE OR ALTER PROCEDURE dbo.GetChannelsByUserId
    @UserId BIGINT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT
        c.Id AS ChannelId,
        c.Ts AS [Timestamp],
        c.Name AS ChannelName
    FROM
        dbo.Channel c
    INNER JOIN
        dbo.ChannelUser cu
    ON
        cu.ChannelId = c.Id
    WHERE
        cu.UserId = @UserId
    ORDER BY
        c.Ts ASC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.GetChannelNotesByUserId
    @UserId BIGINT,
    @ChannelId BIGINT
AS
BEGIN
    SET NOCOUNT ON;
    SELECT
        c.Id AS ChannelId,
        c.Name AS ChannelName,
        n.Id AS NoteId,
        n.UserId AS CreatedByUserId,
        n.Message AS Message,
        n.Ts AS [Timestamp]
    FROM
        dbo.Channel c
    INNER JOIN
        dbo.ChannelUser cu
    ON
        cu.ChannelId = c.Id
    INNER JOIN
        dbo.ChannelNote cn
    ON
        cn.ChannelId = c.Id
    INNER JOIN
        dbo.Note n
    ON
        n.Id = cn.NoteId
    WHERE
        c.Id = @ChannelId
    AND
        cu.UserId = @UserId
    ORDER BY
        n.Ts ASC,
        n.Id ASC;
END;
GO

CREATE OR ALTER PROCEDURE dbo.CreateChannel
    @UserId BIGINT,
    @ChannelName NVARCHAR(255)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @ChannelId BIGINT;
    DECLARE @Timestamp DATETIME2(3) = SYSUTCDATETIME();
    BEGIN TRY
        -- Validate user
        IF NOT EXISTS (
            SELECT 1
            FROM dbo.[User]
            WHERE Id = @UserId
        )
            THROW 50001, 'User does not exist.', 1;
        -- Validate channel name
        IF @ChannelName IS NULL
            OR LEN(TRIM(@ChannelName)) = 0
            THROW 50002, 'Channel name is required.', 1;
        BEGIN TRANSACTION;
        -- Create channel
        INSERT INTO dbo.Channel
        (
            UserId,
            Name,
            Ts
        )
        VALUES
        (
            @UserId,
            TRIM(@ChannelName),
            @Timestamp
        );
        -- Retrieve newly created channel ID
        SET @ChannelId = SCOPE_IDENTITY();
        -- Grant channel creator access
        INSERT INTO dbo.ChannelUser
        (
            ChannelId,
            UserId,
            Ts
        )
        VALUES
        (
            @ChannelId,
            @UserId,
            @Timestamp
        );
        COMMIT TRANSACTION;
        -- Return newly created channel
        SELECT
            Id AS ChannelId,
            UserId AS CreatedByUserId,
            Name AS ChannelName,
            Ts AS [Timestamp]
        FROM dbo.Channel
        WHERE Id = @ChannelId;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.UpdateChannelName
    @ChannelId BIGINT,
    @UserId BIGINT,
    @ChannelName NVARCHAR(255)
AS
BEGIN
    SET NOCOUNT ON;
    -- Validate channel name
    IF @ChannelName IS NULL
        OR LEN(TRIM(@ChannelName)) = 0
        THROW 50001, 'Channel name is required.', 1;
    -- Update channel only if user is the original creator
    UPDATE dbo.Channel
    SET
        Name = TRIM(@ChannelName)
    WHERE
        Id = @ChannelId
    AND
        UserId = @UserId;
    -- Verify channel was updated
    IF @@ROWCOUNT = 0
        THROW 50002,
            'Channel does not exist or user is not authorized to update it.',
            1;
    -- Return updated channel
    SELECT
        Id AS ChannelId,
        UserId AS CreatedByUserId,
        Name AS ChannelName,
        Ts AS [Timestamp]
    FROM dbo.Channel
    WHERE Id = @ChannelId;
END;
GO

CREATE OR ALTER PROCEDURE dbo.AddUserToChannel
    @ChannelId BIGINT,
    @UserId BIGINT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO dbo.ChannelUser
    (
        ChannelId,
        UserId,
        Ts
    )
    VALUES
    (
        @ChannelId,
        @UserId,
        SYSUTCDATETIME()
    );
    SELECT CAST(SCOPE_IDENTITY() AS BIGINT) AS ChannelUserId;
END;
GO

CREATE OR ALTER PROCEDURE dbo.RemoveUserFromChannel
    @ChannelId BIGINT,
    @UserId BIGINT
AS
BEGIN
    SET NOCOUNT ON;
    DELETE FROM dbo.ChannelUser
    WHERE ChannelId = @ChannelId
    AND UserId = @UserId;
    SELECT @@ROWCOUNT AS RowsDeleted;
END;
GO

CREATE OR ALTER PROCEDURE dbo.CreateChannelNote
    @ChannelId BIGINT,
    @UserId BIGINT,
    @Message NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;
    DECLARE @NoteId BIGINT;
    DECLARE @Timestamp DATETIME2(3) = SYSUTCDATETIME();
    BEGIN TRY
        BEGIN TRANSACTION;
        -- Verify user has access to the channel
        IF NOT EXISTS (
            SELECT 1
            FROM dbo.ChannelUser WITH (HOLDLOCK)
            WHERE ChannelId = @ChannelId
            AND UserId = @UserId
        )
            THROW 50001, 'User does not have access to channel.', 1;
        -- Create the note
        INSERT INTO dbo.Note
        (
            UserId,
            Message,
            Ts
        )
        VALUES
        (
            @UserId,
            @Message,
            @Timestamp
        );
        -- Retrieve newly created note ID
        SET @NoteId = SCOPE_IDENTITY();
        -- Associate note with channel
        INSERT INTO dbo.ChannelNote
        (
            ChannelId,
            NoteId
        )
        VALUES
        (
            @ChannelId,
            @NoteId
        );
        COMMIT TRANSACTION;
        -- Return newly created note
        SELECT
            @ChannelId AS ChannelId,
            @NoteId AS NoteId,
            @UserId AS CreatedByUserId,
            @Message AS Message,
            @Timestamp AS [Timestamp];
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.UpdateChannelNote
    @ChannelId BIGINT,
    @NoteId BIGINT,
    @UserId BIGINT,
    @Message NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Timestamp DATETIME2(3) = SYSUTCDATETIME();
    -- Update note only if user is the original creator
    -- and still has access to the channel
    UPDATE n
    SET
        n.Message = @Message,
        n.Ts = @Timestamp
    FROM
        dbo.Note n
    INNER JOIN
        dbo.ChannelNote cn
    ON
        cn.NoteId = n.Id
    INNER JOIN
        dbo.ChannelUser cu
    ON
        cu.ChannelId = cn.ChannelId
    WHERE
        n.Id = @NoteId
    AND
        cn.ChannelId = @ChannelId
    AND
        n.UserId = @UserId
    AND
        cu.UserId = @UserId;
    -- Verify note was updated
    IF @@ROWCOUNT = 0
        THROW 50001,
            'Note does not exist or user is not authorized to update it.',
            1;
    -- Return updated note
    SELECT
        @ChannelId AS ChannelId,
        @NoteId AS NoteId,
        @UserId AS CreatedByUserId,
        @Message AS Message,
        @Timestamp AS [Timestamp];
END;
GO


-- 5. VERIFY INSTALLATION (read-only)
SELECT DB_NAME() AS DatabaseName;

SELECT name AS TableName
FROM sys.tables
WHERE schema_id = SCHEMA_ID(N'dbo')
  AND name IN (N'User', N'Note', N'Channel', N'ChannelUser', N'ChannelNote')
ORDER BY name;

SELECT OBJECT_NAME(object_id) AS TableName, name AS IndexName
FROM sys.indexes
WHERE name IN (N'IX_Note_UserId', N'IX_Note_Ts', N'IX_Channel_UserId',
              N'IX_ChannelUser_UserId', N'IX_ChannelNote_NoteId')
ORDER BY TableName, IndexName;

SELECT name AS StoredProcedureName
FROM sys.procedures
WHERE schema_id = SCHEMA_ID(N'dbo')
  AND name IN (N'GetChannelsByUserId', N'GetChannelNotesByUserId',
               N'CreateChannel', N'UpdateChannelName', N'AddUserToChannel',
               N'RemoveUserFromChannel', N'CreateChannelNote', N'UpdateChannelNote')
ORDER BY name;
GO
