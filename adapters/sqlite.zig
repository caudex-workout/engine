//! Public SQLite adapter for optional Caudex persistence capabilities.
//!
//! Import as `@import("caudex_sqlite")`. SQLite handles, SQL, migrations,
//! statements, and physical schema details are private implementation data.

const std = @import("std");
const builtin = @import("builtin");
const caudex = @import("caudex");
const persistence = @import("caudex_persistence");
const tracking = @import("caudex_tracking");
const tracking_protocol = @import("caudex_tracking_protocol");
const portable = @import("caudex_portable");
const c = @cImport({
    @cInclude("sqlite3.h");
});

pub const adapter_version = "0.1.0";
pub const schema_version: u32 = 15;
pub const minimum_schema_version: u32 = 1;

pub const Options = struct {
    busy_timeout_ms: u32 = 250,
    create_if_missing: bool = true,
};

pub const DatabaseKind = enum {
    memory,
    file,
};

pub const Compatibility = enum {
    current,
};

pub const Metadata = struct {
    adapter_version: []const u8,
    schema_version: u32,
    minimum_schema_version: u32,
    latest_schema_version: u32,
    compatibility: Compatibility,
    database_kind: DatabaseKind,
};

pub const OpenError = error{
    Busy,
    Corrupt,
    MigrationFailed,
    UnsupportedSchema,
    OpenFailed,
};

pub const MetadataError = error{
    Busy,
    Corrupt,
    OperationFailed,
};

pub const IntegrityStatus = enum {
    ok,
    corrupt,
};

pub const IntegrityReport = struct {
    status: IntegrityStatus,
};

pub const IntegrityError = error{
    Busy,
    Corrupt,
    OperationFailed,
};

pub const TransferError = error{ DestinationExists, Symlink, Busy, Corrupt, Incompatible, OperationFailed };

pub const TrackingError = persistence.CapabilityError;

/// Preserve omissions so a retry never depends on fresh IDs, time or selection.
pub const QuickLogIntent = struct {
    scope: tracking.Scope,
    command_id: tracking.Id,
    workout_id: ?[]const u8 = null,
    exercise_id: ?[]const u8 = null,
    set_id: ?[]const u8 = null,
    occurred_at: ?[]const u8 = null,
    actual_metrics: []const tracking.Metric,
};

pub const QuickLogResolution = struct {
    workout_id: tracking.Id,
    membership_id: tracking.Id,
    set_id: tracking.Id,
    add_command_id: tracking.Id,
    occurred_at: tracking.Timestamp,
    expected_revision: u64,
};

const QuickLogReceipt = struct {
    quick_log_v1: QuickLogIntent,
    resolution: QuickLogResolution,
    workout: tracking.Workout,
};

/// Opaque connection handle. Its representation is not public API.
pub const Adapter = opaque {
    pub fn close(self: *Adapter) void {
        _ = c.sqlite3_close(raw(self));
    }

    pub fn metadata(self: *Adapter) MetadataError!Metadata {
        var query = self.prepare(
            "SELECT COALESCE(MAX(version), 0) FROM schema_migrations",
        ) catch |err| return mapMetadataError(err);
        defer query.finalize();
        if (!(query.row() catch |err| return mapMetadataError(err)))
            return error.Corrupt;
        const current = c.sqlite3_column_int64(query.raw, 0);
        if (current < 0 or current > std.math.maxInt(u32))
            return error.Corrupt;
        const filename = c.sqlite3_db_filename(raw(self), "main");
        const kind: DatabaseKind = if (filename == null or filename[0] == 0)
            .memory
        else
            .file;
        return .{
            .adapter_version = adapter_version,
            .schema_version = @intCast(current),
            .minimum_schema_version = minimum_schema_version,
            .latest_schema_version = schema_version,
            .compatibility = .current,
            .database_kind = kind,
        };
    }

    /// Checks SQLite's own structural invariants without exposing raw SQLite
    /// diagnostics, which can contain host paths or internal implementation data.
    pub fn integrity(self: *Adapter) IntegrityError!IntegrityReport {
        var query = self.prepare("PRAGMA integrity_check") catch |err| return mapIntegrityError(err);
        defer query.finalize();
        var status: IntegrityStatus = .ok;
        while (query.row() catch |err| return mapIntegrityError(err)) {
            const value = column(query.raw, 0) orelse return error.Corrupt;
            if (!std.mem.eql(u8, value, "ok")) status = .corrupt;
        }
        return .{ .status = status };
    }

    /// Creates a consistent SQLite backup. The destination must be a new regular path.
    pub fn backup(self: *Adapter, io: std.Io, destination: [:0]const u8) TransferError!void {
        try requireNewRegularPath(io, destination);
        try copyToPath(self, io, destination);
    }

    /// Validates a source database before copying it into this open database.
    pub fn restore(self: *Adapter, io: std.Io, source_path: [:0]const u8) TransferError!void {
        try requireExistingRegularPath(io, source_path);
        const source = open(source_path, .{ .create_if_missing = false }) catch |err| return mapTransferOpenError(err);
        defer source.close();
        const report = source.integrity() catch |err| return mapTransferIntegrityError(err);
        if (report.status != .ok) return error.Corrupt;
        try copyDatabase(self, source);
    }

    pub fn catalogSource(self: *Adapter) persistence.CatalogSource {
        return .{ .context = self, .load_fn = loadCatalogCallback };
    }

    pub fn historySource(self: *Adapter) persistence.HistorySource {
        return .{ .context = self, .load_fn = loadHistoryCallback };
    }

    pub fn stateStore(self: *Adapter) persistence.MethodologyStateStore {
        return .{
            .context = self,
            .load_fn = loadStateCallback,
            .compare_and_set_fn = compareAndSetStateCallback,
        };
    }

    /// Stores host-owned persistent athlete profiles separately from program
    /// and progression state. The adapter assigns the programming revision;
    /// callers use it as the optimistic-concurrency token.
    pub fn athleteProfileStore(self: *Adapter) persistence.AthleteProfileStore {
        return .{
            .context = self,
            .load_fn = loadAthleteProfileCallback,
            .compare_and_set_fn = compareAndSetAthleteProfileCallback,
        };
    }

    pub fn programDefinitionStore(self: *Adapter) persistence.ProgramDefinitionStore {
        return .{ .context = self, .load_fn = loadProgramDefinitionCallback, .put_fn = putProgramDefinitionCallback };
    }

    pub fn programInstanceStore(self: *Adapter) persistence.ProgramInstanceStore {
        return .{ .context = self, .load_fn = loadProgramInstanceCallback, .compare_and_set_fn = compareAndSetProgramInstanceCallback };
    }

    pub fn programOccurrenceStore(self: *Adapter) persistence.ProgramOccurrenceStore {
        return .{ .context = self, .load_fn = loadProgramOccurrenceCallback, .append_fn = appendProgramOccurrenceCallback };
    }

    pub fn templateStore(self: *Adapter) persistence.WorkoutTemplateStore {
        return .{ .context = self, .load_fn = loadTemplateCallback, .put_fn = putTemplateCallback };
    }

    pub fn recoveryStore(self: *Adapter) persistence.WorkflowRecoveryStore {
        return .{ .context = self, .load_fn = loadRecoveryCallback, .put_fn = putRecoveryCallback };
    }

    pub fn recommendationJournal(self: *Adapter) persistence.RecommendationJournal {
        return .{ .context = self, .append_fn = appendAcceptedRecommendationCallback };
    }

    pub fn portableStore(self: *Adapter) persistence.PortableDataStore {
        return .{ .context = self, .export_fn = exportPortableCallback, .import_fn = importPortableCallback };
    }

    /// Persists a pure workflow-instantiated workout and its immutable
    /// provenance/prescription as one SQLite transaction.
    pub fn saveInstantiatedWorkout(self: *Adapter, allocator: std.mem.Allocator, workout: tracking.Workout) TrackingError!void {
        try self.execute("BEGIN IMMEDIATE");
        errdefer self.execute("ROLLBACK") catch {};
        try insertTrackedWorkout(self, allocator, workout);
        try persistWorkoutState(self, allocator, workout);
        try self.execute("COMMIT");
    }

    pub fn startWorkout(
        self: *Adapter,
        allocator: std.mem.Allocator,
        command: tracking.StartWorkoutCommand,
    ) TrackingError!tracking.CommandResult {
        return startTrackedWorkout(self, allocator, command);
    }

    pub fn completeWorkout(self: *Adapter, allocator: std.mem.Allocator, command: tracking.CompleteWorkoutCommand) TrackingError!tracking.CommandResult {
        return changeTrackedWorkout(self, allocator, .{ .complete_workout = command });
    }

    pub fn cancelWorkout(self: *Adapter, allocator: std.mem.Allocator, command: tracking.CancelWorkoutCommand) TrackingError!tracking.CommandResult {
        return changeTrackedWorkout(self, allocator, .{ .cancel_workout = command });
    }

    pub fn pauseWorkout(self: *Adapter, allocator: std.mem.Allocator, command: tracking.SessionCommand) TrackingError!tracking.CommandResult {
        return changeTrackedWorkout(self, allocator, .{ .pause_workout = command });
    }

    pub fn resumeWorkout(self: *Adapter, allocator: std.mem.Allocator, command: tracking.SessionCommand) TrackingError!tracking.CommandResult {
        return changeTrackedWorkout(self, allocator, .{ .resume_workout = command });
    }

    pub fn abandonWorkout(self: *Adapter, allocator: std.mem.Allocator, command: tracking.SessionCommand) TrackingError!tracking.CommandResult {
        return changeTrackedWorkout(self, allocator, .{ .abandon_workout = command });
    }

    pub fn swapExercise(self: *Adapter, allocator: std.mem.Allocator, command: tracking.SwapExerciseCommand) TrackingError!tracking.CommandResult {
        return changeTrackedWorkout(self, allocator, .{ .swap_exercise = command });
    }

    pub fn duplicateSet(self: *Adapter, allocator: std.mem.Allocator, command: tracking.DuplicateSetCommand) TrackingError!tracking.CommandResult {
        return changeTrackedSets(self, allocator, .{ .duplicate = command });
    }

    pub fn reviseSet(self: *Adapter, allocator: std.mem.Allocator, command: tracking.ReviseSetCommand) TrackingError!tracking.CommandResult {
        return changeTrackedSets(self, allocator, .{ .revise = command });
    }

    pub fn annotate(self: *Adapter, allocator: std.mem.Allocator, command: tracking.AnnotateCommand) TrackingError!tracking.CommandResult {
        return changeTrackedWorkout(self, allocator, .{ .annotate = command });
    }

    pub fn readWorkout(
        self: *Adapter,
        allocator: std.mem.Allocator,
        query: tracking.ReadWorkoutQuery,
    ) TrackingError!tracking.ReadWorkoutResult {
        return readTrackedWorkout(self, allocator, query);
    }

    pub fn listActiveWorkouts(
        self: *Adapter,
        allocator: std.mem.Allocator,
        query: tracking.ListActiveWorkoutsQuery,
    ) TrackingError!tracking.ActiveWorkoutSelection {
        return listTrackedActiveWorkouts(self, allocator, query);
    }

    pub fn listHistory(self: *Adapter, allocator: std.mem.Allocator, query: tracking.HistoryQuery) TrackingError!tracking.HistoryPage {
        return listTrackedHistory(self, allocator, query);
    }

    pub fn lastPerformance(self: *Adapter, allocator: std.mem.Allocator, query: tracking.LastPerformanceQuery) TrackingError!tracking.LastPerformanceResult {
        return lastTrackedPerformance(self, allocator, query);
    }

    pub fn correctSet(self: *Adapter, allocator: std.mem.Allocator, command: tracking.CorrectSetCommand) TrackingError!tracking.CorrectionResult {
        return correctTrackedSet(self, allocator, command);
    }

    pub fn createExercise(self: *Adapter, allocator: std.mem.Allocator, command: tracking.CreateExerciseCommand) TrackingError!tracking.CatalogCommandResult {
        return changeManagedCatalog(self, allocator, .{ .create = command });
    }

    pub fn editExercise(self: *Adapter, allocator: std.mem.Allocator, command: tracking.EditExerciseCommand) TrackingError!tracking.CatalogCommandResult {
        return changeManagedCatalog(self, allocator, .{ .edit = command });
    }

    pub fn archiveExercise(self: *Adapter, allocator: std.mem.Allocator, command: tracking.ChangeExerciseAvailabilityCommand) TrackingError!tracking.CatalogCommandResult {
        return changeManagedCatalog(self, allocator, .{ .archive = command });
    }

    pub fn restoreExercise(self: *Adapter, allocator: std.mem.Allocator, command: tracking.ChangeExerciseAvailabilityCommand) TrackingError!tracking.CatalogCommandResult {
        return changeManagedCatalog(self, allocator, .{ .restore = command });
    }

    pub fn readManagedExercise(self: *Adapter, allocator: std.mem.Allocator, query: tracking.ReadExerciseQuery) TrackingError!tracking.ReadExerciseResult {
        return readManagedCatalogExercise(self, allocator, query);
    }

    pub fn searchExercises(self: *Adapter, allocator: std.mem.Allocator, query: tracking.SearchExercisesQuery) TrackingError!tracking.SearchExercisesResult {
        return searchManagedCatalog(self, allocator, query);
    }

    pub fn listExercises(self: *Adapter, allocator: std.mem.Allocator, query: tracking.ListExercisesQuery) TrackingError!tracking.ListExercisesResult {
        return listManagedCatalog(self, allocator, query);
    }

    pub fn addExercise(
        self: *Adapter,
        allocator: std.mem.Allocator,
        command: tracking.AddExerciseCommand,
    ) TrackingError!tracking.CommandResult {
        return changeTrackedExercises(self, allocator, .{ .add = command });
    }

    pub fn removeExercise(
        self: *Adapter,
        allocator: std.mem.Allocator,
        command: tracking.RemoveExerciseCommand,
    ) TrackingError!tracking.CommandResult {
        return changeTrackedExercises(self, allocator, .{ .remove = command });
    }

    pub fn reorderExercise(
        self: *Adapter,
        allocator: std.mem.Allocator,
        command: tracking.ReorderExerciseCommand,
    ) TrackingError!tracking.CommandResult {
        return changeTrackedExercises(self, allocator, .{ .reorder = command });
    }

    pub fn addSet(self: *Adapter, allocator: std.mem.Allocator, command: tracking.AddSetCommand) TrackingError!tracking.CommandResult {
        return changeTrackedSets(self, allocator, .{ .add = command });
    }
    pub fn completeSet(self: *Adapter, allocator: std.mem.Allocator, command: tracking.CompleteSetCommand) TrackingError!tracking.CommandResult {
        return changeTrackedSets(self, allocator, .{ .complete = command });
    }
    /// Call before resolving defaults. quickLog repeats this check under the writer lock.
    pub fn replayQuickLog(
        self: *Adapter,
        allocator: std.mem.Allocator,
        intent: QuickLogIntent,
    ) TrackingError!?tracking.CommandResult {
        const conflict = try conflictingReceipt(self, allocator, intent.scope, intent.command_id) orelse
            return null;
        const rejected: tracking.CommandResult = .{ .rejected = conflict };
        const payload = try loadSetReceipt(self, allocator, intent.scope, intent.command_id) orelse
            return rejected;
        defer allocator.free(payload);
        // Ordinary set receipts predate quick logging and cannot prove the original intent.
        if (!std.mem.startsWith(u8, payload, "{\"quick_log_v1\":")) return rejected;
        const receipt = std.json.parseFromSliceLeaky(QuickLogReceipt, allocator, payload, .{
            .allocate = .alloc_always,
        }) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidData;
        const saved = receipt.quick_log_v1;
        const workout = receipt.workout;
        if (!saved.command_id.eql(intent.command_id) or
            !workout.scope.host_scope_key.eql(intent.scope.host_scope_key) or
            !std.mem.eql(u8, athleteKey(workout.scope), athleteKey(intent.scope)) or
            !workout.id.eql(receipt.resolution.workout_id)) return error.InvalidData;
        const original = try encodeAlloc(allocator, saved);
        defer allocator.free(original);
        const supplied = try encodeAlloc(allocator, intent);
        defer allocator.free(supplied);
        if (!std.mem.eql(u8, original, supplied)) return rejected;
        return .{ .accepted = .{
            .command_id = saved.command_id,
            .disposition = .replayed,
            .workout = workout,
        } };
    }

    /// Atomically append a working set if needed and log it. Use a request arena.
    pub fn quickLog(
        self: *Adapter,
        allocator: std.mem.Allocator,
        intent: QuickLogIntent,
        resolved: QuickLogResolution,
    ) TrackingError!tracking.CommandResult {
        try self.execute("BEGIN IMMEDIATE");
        errdefer self.execute("ROLLBACK") catch {};
        const result = try applyQuickLog(self, allocator, intent, resolved);
        try self.execute(if (result == .accepted) "COMMIT" else "ROLLBACK");
        return result;
    }

    pub fn logSet(self: *Adapter, allocator: std.mem.Allocator, command: tracking.LogSetCommand) TrackingError!tracking.CommandResult {
        return self.completeSet(allocator, command);
    }
    pub fn skipSet(self: *Adapter, allocator: std.mem.Allocator, command: tracking.SkipSetCommand) TrackingError!tracking.CommandResult {
        return changeTrackedSets(self, allocator, .{ .skip = command });
    }
    pub fn reopenSet(self: *Adapter, allocator: std.mem.Allocator, command: tracking.ReopenSetCommand) TrackingError!tracking.CommandResult {
        return changeTrackedSets(self, allocator, .{ .reopen = command });
    }
    pub fn removeSet(self: *Adapter, allocator: std.mem.Allocator, command: tracking.RemoveSetCommand) TrackingError!tracking.CommandResult {
        return changeTrackedSets(self, allocator, .{ .remove = command });
    }
    pub fn reorderSet(self: *Adapter, allocator: std.mem.Allocator, command: tracking.ReorderSetCommand) TrackingError!tracking.CommandResult {
        return changeTrackedSets(self, allocator, .{ .reorder = command });
    }

    pub fn replaceCatalog(
        self: *Adapter,
        allocator: std.mem.Allocator,
        scope: persistence.CatalogScope,
        exercises: []const persistence.canonical.Exercise,
    ) persistence.CapabilityError!void {
        try self.execute("BEGIN IMMEDIATE");
        errdefer self.execute("ROLLBACK") catch {};

        var archive_statement = try self.prepare(
            "UPDATE catalog SET archived = 1, revision = revision + 1, updated_at = ?2 WHERE host_scope_key = ?1 AND archived = 0",
        );
        defer archive_statement.finalize();
        try archive_statement.bindText(1, scope.host_scope_key);
        try archive_statement.bindText(2, scope.as_of);
        try archive_statement.done();

        var insert_statement = try self.prepare(
            \\INSERT INTO catalog (host_scope_key, exercise_id, payload, archived, revision, updated_at)
            \\VALUES (?1, ?2, ?3, 0, 1, ?4)
            \\ON CONFLICT (host_scope_key, exercise_id) DO UPDATE SET
            \\  payload = excluded.payload,
            \\  archived = 0, revision = catalog.revision + 1,
            \\  updated_at = excluded.updated_at
        );
        defer insert_statement.finalize();
        for (exercises) |exercise| {
            const payload = try encodeAlloc(allocator, exercise);
            defer allocator.free(payload);
            try insert_statement.bindText(1, scope.host_scope_key);
            try insert_statement.bindText(2, exercise.id);
            try insert_statement.bindText(3, payload);
            try insert_statement.bindText(4, scope.as_of);
            try insert_statement.done();
            try insert_statement.reset();
            try self.replaceCatalogSearchTerms(scope.host_scope_key, exercise);
        }
        try self.execute("COMMIT");
    }

    fn changeManagedCatalog(self: *Adapter, allocator: std.mem.Allocator, command: tracking.CatalogCommand) TrackingError!tracking.CatalogCommandResult {
        const payload = try encodeAlloc(allocator, command);
        defer allocator.free(payload);
        const command_metadata, const scope, const exercise_id = switch (command) {
            .create => |value| .{ value.metadata, value.host_scope_key, value.exercise.id },
            .edit => |value| .{ value.metadata, value.host_scope_key, value.exercise.id },
            .archive, .restore => |value| .{ value.metadata, value.host_scope_key, value.exercise_id.bytes },
        };
        try self.execute("BEGIN IMMEDIATE");
        errdefer self.execute("ROLLBACK") catch {};
        if (try self.loadCatalogReceipt(allocator, scope, command_metadata.command_id)) |prior| {
            defer allocator.free(prior);
            if (!std.mem.eql(u8, prior, payload)) {
                const rejected = try ownCatalogRejected(allocator, command_metadata.command_id, .{ .code = tracking.issue_codes.command_payload_conflict, .category = .conflict, .severity = .@"error", .message = "The command ID was already used with another payload." });
                try self.execute("ROLLBACK");
                return rejected;
            }
            const current = (try self.loadManagedExercise(allocator, scope, exercise_id)) orelse return error.InvalidData;
            const accepted = tracking.AcceptedCatalogCommand{ .command_id = try ownId(allocator, command_metadata.command_id), .disposition = .replayed, .exercise = current };
            try self.execute("COMMIT");
            return .{ .accepted = accepted };
        }
        const current = try self.loadManagedExercise(allocator, scope, exercise_id);
        var issues: [1]tracking.Issue = undefined;
        const decided = tracking.applyCatalogCommand(.{ .exercises = if (current) |value| &.{value} else &.{} }, command, &issues) catch return error.InvalidData;
        const accepted = switch (decided) {
            .accepted => |value| value,
            .rejected => |rejected| {
                const owned = try ownCatalogRejected(allocator, rejected.command_id, rejected.issues[0]);
                try self.execute("ROLLBACK");
                return owned;
            },
        };
        try self.persistManagedExercise(allocator, accepted.exercise);
        try self.insertCatalogReceipt(scope, command_metadata.command_id, exercise_id, payload);
        const owned = try ownAcceptedCatalog(allocator, accepted);
        try self.execute("COMMIT");
        return .{ .accepted = owned };
    }

    fn loadManagedExercise(self: *Adapter, allocator: std.mem.Allocator, scope: tracking.Id, exercise_id: []const u8) TrackingError!?tracking.ManagedExercise {
        var statement = try self.prepare(
            \\SELECT payload, revision, archived, updated_at FROM catalog
            \\WHERE host_scope_key = ?1 AND exercise_id = ?2
        );
        defer statement.finalize();
        try statement.bindText(1, scope.bytes);
        try statement.bindText(2, exercise_id);
        if (!try statement.row()) return null;
        const revision = c.sqlite3_column_int64(statement.raw, 1);
        const archived = c.sqlite3_column_int(statement.raw, 2);
        if (revision <= 0 or (archived != 0 and archived != 1)) return error.InvalidData;
        return .{
            .host_scope_key = try ownId(allocator, scope),
            .exercise = try parseColumn(persistence.canonical.Exercise, allocator, statement.raw, 0),
            .revision = @intCast(revision),
            .availability = if (archived == 0) .active else .archived,
            .updated_at = .{ .bytes = try dupeColumn(allocator, statement.raw, 3) },
        };
    }

    fn persistManagedExercise(self: *Adapter, allocator: std.mem.Allocator, managed: tracking.ManagedExercise) TrackingError!void {
        const payload = try encodeAlloc(allocator, managed.exercise);
        defer allocator.free(payload);
        var statement = try self.prepare(
            \\INSERT INTO catalog (host_scope_key, exercise_id, payload, archived, revision, updated_at)
            \\VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            \\ON CONFLICT (host_scope_key, exercise_id) DO UPDATE SET
            \\ payload = excluded.payload, archived = excluded.archived,
            \\ revision = excluded.revision, updated_at = excluded.updated_at
        );
        defer statement.finalize();
        try statement.bindText(1, managed.host_scope_key.bytes);
        try statement.bindText(2, managed.exercise.id);
        try statement.bindText(3, payload);
        try statement.bindInt(4, @intFromBool(managed.availability == .archived));
        try statement.bindInt(5, managed.revision);
        try statement.bindText(6, managed.updated_at.bytes);
        try statement.done();
        try self.replaceCatalogSearchTerms(managed.host_scope_key.bytes, managed.exercise);
    }

    fn replaceCatalogSearchTerms(self: *Adapter, scope: []const u8, exercise: persistence.canonical.Exercise) TrackingError!void {
        var delete = try self.prepare("DELETE FROM catalog_search_terms WHERE host_scope_key = ?1 AND exercise_id = ?2");
        defer delete.finalize();
        try delete.bindText(1, scope);
        try delete.bindText(2, exercise.id);
        try delete.done();
        var insert = try self.prepare("INSERT OR IGNORE INTO catalog_search_terms (host_scope_key, exercise_id, term) VALUES (?1, ?2, lower(?3))");
        defer insert.finalize();
        try insertSearchTerm(insert, scope, exercise.id, exercise.id);
        if (exercise.name) |name| try insertSearchTerm(insert, scope, exercise.id, name);
        for (exercise.aliases) |alias| try insertSearchTerm(insert, scope, exercise.id, alias);
    }

    fn loadCatalogReceipt(self: *Adapter, allocator: std.mem.Allocator, scope: tracking.Id, command_id: tracking.Id) TrackingError!?[]const u8 {
        var statement = try self.prepare("SELECT payload_json FROM catalog_command_receipts WHERE host_scope_key = ?1 AND command_id = ?2");
        defer statement.finalize();
        try statement.bindText(1, scope.bytes);
        try statement.bindText(2, command_id.bytes);
        if (!try statement.row()) return null;
        return try dupeColumn(allocator, statement.raw, 0);
    }

    fn insertCatalogReceipt(self: *Adapter, scope: tracking.Id, command_id: tracking.Id, exercise_id: []const u8, payload: []const u8) TrackingError!void {
        var statement = try self.prepare("INSERT INTO catalog_command_receipts (host_scope_key, command_id, exercise_id, payload_json) VALUES (?1, ?2, ?3, ?4)");
        defer statement.finalize();
        try statement.bindText(1, scope.bytes);
        try statement.bindText(2, command_id.bytes);
        try statement.bindText(3, exercise_id);
        try statement.bindText(4, payload);
        try statement.done();
    }

    fn readManagedCatalogExercise(self: *Adapter, allocator: std.mem.Allocator, query: tracking.ReadExerciseQuery) TrackingError!tracking.ReadExerciseResult {
        if (try self.loadManagedExercise(allocator, query.host_scope_key, query.exercise_id.bytes)) |value| return .{ .found = value };
        return .{ .not_found = .{ .code = tracking.issue_codes.catalog_exercise_not_found, .category = .not_found, .severity = .@"error", .message = "The exercise does not exist in this scope." } };
    }

    fn searchManagedCatalog(self: *Adapter, allocator: std.mem.Allocator, query: tracking.SearchExercisesQuery) TrackingError!tracking.SearchExercisesResult {
        if (query.text.len == 0 or query.text.len > 200 or !std.unicode.utf8ValidateSlice(query.text) or query.max_results == 0 or query.max_results > 100)
            return .{ .rejected = .{ .code = tracking.issue_codes.catalog_invalid_query, .category = .validation, .severity = .@"error", .message = "Catalog search requires non-empty text and a limit from 1 to 100." } };
        var statement = try self.prepare(
            \\SELECT DISTINCT c.exercise_id FROM catalog_search_terms AS s
            \\JOIN catalog AS c ON c.host_scope_key = s.host_scope_key AND c.exercise_id = s.exercise_id
            \\WHERE s.host_scope_key = ?1 AND s.term >= lower(?2)
            \\ AND s.term < lower(?2) || X'f48fbfbf' AND (?3 = 1 OR c.archived = 0)
            \\ORDER BY c.exercise_id LIMIT ?4
        );
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key.bytes);
        try statement.bindText(2, query.text);
        try statement.bindInt(3, @intFromBool(query.include_archived));
        try statement.bindInt(4, query.max_results);
        var values: std.ArrayList(tracking.ManagedExercise) = .empty;
        errdefer values.deinit(allocator);
        while (try statement.row()) {
            const id = try dupeColumn(allocator, statement.raw, 0);
            defer allocator.free(id);
            const exercise = (try self.loadManagedExercise(allocator, query.host_scope_key, id)) orelse
                return error.InvalidData;
            try values.append(allocator, exercise);
        }
        return .{ .found = try values.toOwnedSlice(allocator) };
    }

    fn listManagedCatalog(self: *Adapter, allocator: std.mem.Allocator, query: tracking.ListExercisesQuery) TrackingError!tracking.ListExercisesResult {
        if (query.max_results == 0 or query.max_results > 100)
            return .{ .rejected = .{ .code = tracking.issue_codes.catalog_invalid_query, .category = .validation, .severity = .@"error", .message = "Catalog listing requires a limit from 1 to 100." } };
        var statement = try self.prepare(
            \\SELECT exercise_id FROM catalog
            \\WHERE host_scope_key = ?1 AND (?2 = 1 OR archived = 0)
            \\ORDER BY exercise_id LIMIT ?3
        );
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key.bytes);
        try statement.bindInt(2, @intFromBool(query.include_archived));
        try statement.bindInt(3, query.max_results);
        var values: std.ArrayList(tracking.ManagedExercise) = .empty;
        errdefer values.deinit(allocator);
        while (try statement.row()) {
            const id = try dupeColumn(allocator, statement.raw, 0);
            defer allocator.free(id);
            const exercise = (try self.loadManagedExercise(allocator, query.host_scope_key, id)) orelse
                return error.InvalidData;
            try values.append(allocator, exercise);
        }
        return .{ .found = try values.toOwnedSlice(allocator) };
    }

    pub fn appendCompletedWorkout(
        self: *Adapter,
        allocator: std.mem.Allocator,
        host_scope_key: []const u8,
        workout: persistence.canonical.CompletedWorkout,
    ) persistence.CapabilityError!void {
        try self.appendCompletedRecord(allocator, .{ .hostScopeKey = host_scope_key, .workout = workout });
    }

    fn appendCompletedRecord(
        self: *Adapter,
        allocator: std.mem.Allocator,
        record: portable.CompletedWorkoutRecord,
    ) persistence.CapabilityError!void {
        const workout = record.workout;
        const payload = try encodeAlloc(allocator, workout);
        defer allocator.free(payload);
        var statement = try self.prepare(
            \\INSERT INTO history
            \\  (host_scope_key, completed_at, workout_id, payload, elapsed_ms, active_ms)
            \\VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            \\ON CONFLICT (host_scope_key, completed_at, workout_id)
            \\DO UPDATE SET payload = excluded.payload, elapsed_ms = excluded.elapsed_ms,
            \\ active_ms = excluded.active_ms
        );
        defer statement.finalize();
        try statement.bindText(1, record.hostScopeKey);
        try statement.bindText(2, workout.completedAt);
        try statement.bindText(3, workout.id);
        try statement.bindText(4, payload);
        if (record.timing) |timing| {
            try statement.bindInt(5, timing.elapsedMs);
            try statement.bindInt(6, timing.activeMs);
        } else {
            try statement.bindNull(5);
            try statement.bindNull(6);
        }
        try statement.done();
    }

    fn migrate(self: *Adapter) persistence.AdapterError!void {
        try self.execute(
            \\CREATE TABLE IF NOT EXISTS schema_migrations (
            \\  version INTEGER PRIMARY KEY
            \\)
        );
        var query = try self.prepare(
            "SELECT COALESCE(MAX(version), 0) FROM schema_migrations",
        );
        defer query.finalize();
        if (!try query.row()) return error.InvalidData;
        const current = c.sqlite3_column_int64(query.raw, 0);
        if (current < 0) return error.InvalidData;
        if (current > schema_version) return error.UnsupportedVersion;
        if (current == schema_version) return;

        if (current < 1) try self.applyMigration(
            1,
            @embedFile("sqlite/migrations/001_initial.sql"),
        );
        if (current < 2) try self.applyMigration(
            2,
            @embedFile("sqlite/migrations/002_tracking_start.sql"),
        );
        if (current < 3) try self.applyMigration(
            3,
            @embedFile("sqlite/migrations/003_tracking_exercises.sql"),
        );
        if (current < 4) try self.applyMigration(
            4,
            @embedFile("sqlite/migrations/004_tracking_sets.sql"),
        );
        if (current < 5) try self.applyMigration(
            5,
            @embedFile("sqlite/migrations/005_tracking_workout_end.sql"),
        );
        if (current < 6) try self.applyMigration(
            6,
            @embedFile("sqlite/migrations/006_catalog_management.sql"),
        );
        if (current < 7) try self.applyMigration(
            7,
            @embedFile("sqlite/migrations/007_history_queries.sql"),
        );
        if (current < 8) try self.applyMigration(
            8,
            @embedFile("sqlite/migrations/008_workflow_persistence.sql"),
        );
        if (current < 9) try self.applyMigration(
            9,
            @embedFile("sqlite/migrations/009_accepted_recommendations.sql"),
        );
        if (current < 10) try self.applyMigration(
            10,
            @embedFile("sqlite/migrations/010_tracking_exercise_receipts.sql"),
        );
        if (current < 11) try self.applyMigration(
            11,
            @embedFile("sqlite/migrations/011_programming_hierarchy.sql"),
        );
        if (current < 12) try self.applyMigration(
            12,
            @embedFile("sqlite/migrations/012_athlete_profiles.sql"),
        );
        if (current < 13) try self.applyMigration(
            13,
            @embedFile("sqlite/migrations/013_program_planning.sql"),
        );
        if (current < 14) try self.applyMigration(
            14,
            @embedFile("sqlite/migrations/014_workout_lifecycle.sql"),
        );
        if (current < 15) try self.applyMigration(
            15,
            @embedFile("sqlite/migrations/015_workout_timing.sql"),
        );
    }

    fn applyMigration(
        self: *Adapter,
        version: u32,
        script: []const u8,
    ) persistence.AdapterError!void {
        try self.execute("BEGIN IMMEDIATE");
        errdefer self.execute("ROLLBACK") catch {};
        const already_applied = blk: {
            var existing = try self.prepare(
                "SELECT 1 FROM schema_migrations WHERE version >= ?1 LIMIT 1",
            );
            defer existing.finalize();
            try existing.bindInt(1, version);
            break :blk try existing.row();
        };
        if (already_applied) {
            try self.execute("COMMIT");
            return;
        }
        try self.executeScript(script);
        var record = try self.prepare(
            "INSERT INTO schema_migrations (version) VALUES (?1)",
        );
        defer record.finalize();
        try record.bindInt(1, version);
        try record.done();
        try self.execute("COMMIT");
    }

    fn execute(self: *Adapter, sql: []const u8) persistence.AdapterError!void {
        var statement = try self.prepare(sql);
        defer statement.finalize();
        try statement.done();
    }

    fn executeScript(
        self: *Adapter,
        script: []const u8,
    ) persistence.AdapterError!void {
        var statements = std.mem.splitScalar(u8, script, ';');
        while (statements.next()) |part| {
            const sql = std.mem.trim(u8, part, " \n\r\t");
            if (sql.len == 0) continue;
            try self.execute(sql);
        }
    }

    fn prepare(self: *Adapter, sql: []const u8) persistence.AdapterError!Statement {
        var statement: ?*c.sqlite3_stmt = null;
        const status = c.sqlite3_prepare_v2(
            raw(self),
            sql.ptr,
            @intCast(sql.len),
            &statement,
            null,
        );
        if (status != c.SQLITE_OK) return mapStatus(status);
        return .{ .raw = statement orelse return error.OperationFailed };
    }
};

pub fn open(path: [:0]const u8, options: Options) OpenError!*Adapter {
    const timeout = std.math.cast(c_int, options.busy_timeout_ms) orelse return error.OpenFailed;
    var database: ?*c.sqlite3 = null;
    var flags = c.SQLITE_OPEN_READWRITE | c.SQLITE_OPEN_FULLMUTEX;
    if (options.create_if_missing) flags |= c.SQLITE_OPEN_CREATE;
    const status = c.sqlite3_open_v2(path.ptr, &database, flags, null);
    const db = database orelse return mapOpenStatus(status);
    if (status != c.SQLITE_OK) {
        _ = c.sqlite3_close(db);
        return mapOpenStatus(status);
    }
    const adapter: *Adapter = @ptrCast(db);
    errdefer adapter.close();
    if (c.sqlite3_busy_timeout(raw(adapter), timeout) !=
        c.SQLITE_OK) return error.OpenFailed;
    adapter.migrate() catch |err| return mapMigrationError(err);
    return adapter;
}

fn insertSearchTerm(statement: Statement, scope: []const u8, exercise_id: []const u8, term: []const u8) TrackingError!void {
    try statement.bindText(1, scope);
    try statement.bindText(2, exercise_id);
    try statement.bindText(3, term);
    try statement.done();
    try statement.reset();
}

fn ownAcceptedCatalog(allocator: std.mem.Allocator, accepted: tracking.AcceptedCatalogCommand) TrackingError!tracking.AcceptedCatalogCommand {
    const payload = try encodeAlloc(allocator, accepted.exercise.exercise);
    defer allocator.free(payload);
    const exercise = std.json.parseFromSliceLeaky(persistence.canonical.Exercise, allocator, payload, .{ .allocate = .alloc_always }) catch return error.InvalidData;
    return .{
        .command_id = try ownId(allocator, accepted.command_id),
        .disposition = accepted.disposition,
        .exercise = .{
            .host_scope_key = try ownId(allocator, accepted.exercise.host_scope_key),
            .exercise = exercise,
            .revision = accepted.exercise.revision,
            .availability = accepted.exercise.availability,
            .updated_at = .{ .bytes = try allocator.dupe(u8, accepted.exercise.updated_at.bytes) },
        },
    };
}

fn ownCatalogRejected(allocator: std.mem.Allocator, command_id: tracking.Id, issue: tracking.Issue) std.mem.Allocator.Error!tracking.CatalogCommandResult {
    const issues = try allocator.alloc(tracking.Issue, 1);
    issues[0] = issue;
    return .{ .rejected = .{ .command_id = try ownId(allocator, command_id), .issues = issues } };
}

pub fn openInMemory(options: Options) OpenError!*Adapter {
    return open(":memory:", options);
}

fn raw(self: *Adapter) *c.sqlite3 {
    return @ptrCast(@alignCast(self));
}

// Existing receipt tables are partitioned by operation. After the caller has
// checked its own replay, prevent a command ID from crossing those boundaries.
fn conflictingReceipt(
    self: *Adapter,
    allocator: std.mem.Allocator,
    scope: tracking.Scope,
    command_id: tracking.Id,
) TrackingError!?tracking.RejectedCommand {
    var statement = try self.prepare(
        \\SELECT 1 FROM tracking_command_receipts WHERE host_scope_key=?1 AND athlete_id=?2 AND command_id=?3
        \\UNION ALL SELECT 1 FROM tracking_set_command_receipts WHERE host_scope_key=?1 AND athlete_id=?2 AND command_id=?3
        \\UNION ALL SELECT 1 FROM tracking_exercise_command_receipts WHERE host_scope_key=?1 AND athlete_id=?2 AND command_id=?3
        \\UNION ALL SELECT 1 FROM tracking_workout_end_receipts WHERE host_scope_key=?1 AND athlete_id=?2 AND command_id=?3
        \\UNION ALL SELECT 1 FROM tracking_correction_receipts WHERE host_scope_key=?1 AND athlete_id=?2 AND command_id=?3
        \\LIMIT 1
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(scope));
    try statement.bindText(3, command_id.bytes);
    if (!try statement.row()) return null;
    const result = try ownRejected(allocator, .{ .command_id = command_id, .issues = &.{.{
        .code = tracking.issue_codes.command_payload_conflict,
        .category = .conflict,
        .severity = .@"error",
        .message = "The command ID was already used with another payload.",
    }} });
    return result.rejected;
}

fn startTrackedWorkout(
    self: *Adapter,
    allocator: std.mem.Allocator,
    command: tracking.StartWorkoutCommand,
) TrackingError!tracking.CommandResult {
    var issue_storage: [1]tracking.Issue = undefined;
    const validated = tracking.startWorkout(.{}, command, &issue_storage) catch
        unreachable;
    switch (validated) {
        .accepted => {},
        .rejected => |rejected| return ownRejected(allocator, rejected),
    }

    try self.execute("BEGIN IMMEDIATE");
    errdefer self.execute("ROLLBACK") catch {};

    const prior_receipt = try loadStartReceipt(
        self,
        allocator,
        command.scope,
        command.metadata.command_id,
    );
    if (prior_receipt) |receipt| {
        const replay = tracking.startWorkout(
            .{ .start_receipts = &.{receipt} },
            command,
            &issue_storage,
        ) catch unreachable;
        const owned = switch (replay) {
            .accepted => replay,
            .rejected => |rejected| try ownRejected(allocator, rejected),
        };
        try self.execute("COMMIT");
        return owned;
    }

    if (try conflictingReceipt(self, allocator, command.scope, command.metadata.command_id)) |rejected| {
        try self.execute("ROLLBACK");
        return .{ .rejected = rejected };
    }
    const existing = try loadTrackedWorkout(
        self,
        allocator,
        command.scope,
        command.workout_id,
    );
    const decided = tracking.startWorkout(
        .{ .workouts = if (existing) |workout| &.{workout} else &.{} },
        command,
        &issue_storage,
    ) catch unreachable;
    const proposed = switch (decided) {
        .accepted => |accepted| accepted,
        .rejected => |rejected| {
            const owned = try ownRejected(allocator, rejected);
            try self.execute("ROLLBACK");
            return owned;
        },
    };

    try insertTrackedWorkout(self, allocator, proposed.workout);
    const accepted = try readAccepted(self, allocator, proposed);
    try insertStartReceipt(self, command, accepted);
    try self.execute("COMMIT");
    return .{ .accepted = accepted };
}

fn changeTrackedWorkout(
    self: *Adapter,
    allocator: std.mem.Allocator,
    command: tracking.Command,
) TrackingError!tracking.CommandResult {
    // Preserve the receipt bytes written by the original end-workout API.
    const payload = switch (command) {
        .complete_workout => |value| try encodeAlloc(allocator, tracking.EndWorkoutCommand{ .complete = value }),
        .cancel_workout => |value| try encodeAlloc(allocator, tracking.EndWorkoutCommand{ .cancel = value }),
        else => try encodeAlloc(allocator, command),
    };
    defer allocator.free(payload);
    const scope, const workout_id, const command_id = switch (command) {
        inline else => |value| .{ value.scope, value.workout_id, value.metadata.command_id },
    };
    try self.execute("BEGIN IMMEDIATE");
    errdefer self.execute("ROLLBACK") catch {};
    if (try loadEndReceipt(self, allocator, scope, command_id)) |prior| {
        if (!std.mem.eql(u8, prior, payload)) {
            var issues = [1]tracking.Issue{.{
                .code = tracking.issue_codes.command_payload_conflict,
                .category = .conflict,
                .severity = .@"error",
                .message = "The command ID was already used with another payload.",
            }};
            const rejected = try ownRejected(allocator, .{ .command_id = command_id, .issues = &issues });
            try self.execute("ROLLBACK");
            return rejected;
        }
        const current = (try loadTrackedWorkout(self, allocator, scope, workout_id)) orelse return error.InvalidData;
        const accepted = try ownResult(allocator, .{ .command_id = command_id, .disposition = .replayed, .workout = current });
        try self.execute("COMMIT");
        return .{ .accepted = accepted };
    }
    if (try conflictingReceipt(self, allocator, scope, command_id)) |rejected| {
        try self.execute("ROLLBACK");
        return .{ .rejected = rejected };
    }
    const current = try loadTrackedWorkout(self, allocator, scope, workout_id);
    var issue_storage: [1]tracking.Issue = undefined;
    const entry = if (command == .swap_exercise)
        try loadExerciseCatalogEntry(self, allocator, scope.host_scope_key, command.swap_exercise.exercise_id)
    else
        null;
    const memberships = if (current) |value| value.exercises else &.{};
    const exercises = try allocator.alloc(tracking.ExerciseMembership, memberships.len);
    defer allocator.free(exercises);
    const decided = tracking.applyCommand(.{
        .workouts = if (current) |value| &.{value} else &.{},
        .exercise_catalog = if (entry) |value| &.{value} else &.{},
    }, command, exercises, &.{}, &issue_storage) catch return error.InvalidData;
    const proposed = switch (decided) {
        .accepted => |accepted| accepted,
        .rejected => |rejected| {
            const owned = try ownRejected(allocator, rejected);
            try self.execute("ROLLBACK");
            return owned;
        },
    };
    try persistWorkoutState(self, allocator, proposed.workout);
    const accepted = try readAccepted(self, allocator, proposed);
    try insertEndReceipt(self, scope, command_id, workout_id, payload);
    try self.execute("COMMIT");
    return .{ .accepted = accepted };
}

fn loadEndReceipt(self: *Adapter, allocator: std.mem.Allocator, scope: tracking.Scope, command_id: tracking.Id) TrackingError!?[]const u8 {
    var statement = try self.prepare(
        \\SELECT payload_json FROM tracking_workout_end_receipts
        \\WHERE host_scope_key = ?1 AND athlete_id = ?2 AND command_id = ?3
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(scope));
    try statement.bindText(3, command_id.bytes);
    if (!try statement.row()) return null;
    return try dupeColumn(allocator, statement.raw, 0);
}

fn insertEndReceipt(self: *Adapter, scope: tracking.Scope, command_id: tracking.Id, workout_id: tracking.Id, payload: []const u8) TrackingError!void {
    var statement = try self.prepare(
        \\INSERT INTO tracking_workout_end_receipts
        \\  (host_scope_key, athlete_id, command_id, workout_id, payload_json)
        \\VALUES (?1, ?2, ?3, ?4, ?5)
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(scope));
    try statement.bindText(3, command_id.bytes);
    try statement.bindText(4, workout_id.bytes);
    try statement.bindText(5, payload);
    try statement.done();
}

fn readTrackedWorkout(
    self: *Adapter,
    allocator: std.mem.Allocator,
    query: tracking.ReadWorkoutQuery,
) TrackingError!tracking.ReadWorkoutResult {
    const workout = try loadTrackedWorkout(
        self,
        allocator,
        query.scope,
        query.workout_id,
    );
    if (workout) |found| return .{ .found = found };
    return .{ .not_found = .{
        .code = tracking.issue_codes.workout_not_found,
        .category = .not_found,
        .severity = .@"error",
        .message = "No workout matched the requested scope and ID.",
    } };
}

fn listTrackedActiveWorkouts(
    self: *Adapter,
    allocator: std.mem.Allocator,
    query: tracking.ListActiveWorkoutsQuery,
) TrackingError!tracking.ActiveWorkoutSelection {
    var statement = try self.prepare(
        \\SELECT workout_id FROM tracking_workouts
        \\WHERE host_scope_key = ?1 AND athlete_id = ?2 AND status IN ('active', 'paused')
        \\ORDER BY workout_id
    );
    defer statement.finalize();
    try statement.bindText(1, query.scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(query.scope));
    var matches: std.ArrayList(tracking.Workout) = .empty;
    errdefer matches.deinit(allocator);
    var total: usize = 0;
    var first: ?tracking.Workout = null;
    while (try statement.row()) {
        total += 1;
        const workout_id = tracking.Id{
            .bytes = try dupeColumn(allocator, statement.raw, 0),
        };
        const workout = (try loadTrackedWorkout(
            self,
            allocator,
            query.scope,
            workout_id,
        )) orelse return error.InvalidData;
        if (first == null) first = workout;
        if (matches.items.len < query.max_results)
            try matches.append(allocator, workout);
    }
    if (total <= 1) {
        matches.deinit(allocator);
        return if (first) |workout| .{ .one = workout } else .none;
    }
    return .{ .ambiguous = try matches.toOwnedSlice(allocator) };
}

fn listTrackedHistory(self: *Adapter, allocator: std.mem.Allocator, query: tracking.HistoryQuery) TrackingError!tracking.HistoryPage {
    if (query.max_results == 0 or query.max_results > 100) return error.InvalidData;
    if (query.from) |value| _ = tracking.Timestamp.parse(value.bytes) catch return error.InvalidData;
    if (query.through) |value| _ = tracking.Timestamp.parse(value.bytes) catch return error.InvalidData;
    var statement = try self.prepare(
        \\SELECT workout_id FROM tracking_workouts
        \\WHERE host_scope_key = ?1 AND athlete_id = ?2 AND status = 'completed'
        \\ AND (?3 IS NULL OR completed_at >= ?3) AND (?4 IS NULL OR completed_at <= ?4)
        \\ AND (?5 IS NULL OR EXISTS (SELECT 1 FROM tracking_workout_exercises e
        \\   WHERE e.host_scope_key = tracking_workouts.host_scope_key AND e.athlete_id = tracking_workouts.athlete_id
        \\     AND e.workout_id = tracking_workouts.workout_id AND e.exercise_id = ?5))
        \\ AND (?6 IS NULL OR completed_at > ?6 OR (completed_at = ?6 AND workout_id > ?7))
        \\ORDER BY completed_at, workout_id LIMIT ?8
    );
    defer statement.finalize();
    try statement.bindText(1, query.scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(query.scope));
    if (query.from) |value| try statement.bindText(3, value.bytes) else try statement.bindNull(3);
    if (query.through) |value| try statement.bindText(4, value.bytes) else try statement.bindNull(4);
    if (query.exercise_id) |value| try statement.bindText(5, value.bytes) else try statement.bindNull(5);
    if (query.after) |value| {
        try statement.bindText(6, value.completed_at.bytes);
        try statement.bindText(7, value.workout_id.bytes);
    } else {
        try statement.bindNull(6);
        try statement.bindNull(7);
    }
    try statement.bindInt(8, query.max_results);
    var values: std.ArrayList(tracking.Workout) = .empty;
    errdefer values.deinit(allocator);
    while (try statement.row()) {
        const id = tracking.Id{ .bytes = try dupeColumn(allocator, statement.raw, 0) };
        const workout = (try loadTrackedWorkout(self, allocator, query.scope, id)) orelse
            return error.InvalidData;
        try values.append(allocator, workout);
    }
    const next: ?tracking.HistoryCursor = if (values.items.len == query.max_results) blk: {
        const last = values.items[values.items.len - 1];
        break :blk .{
            .completed_at = last.completed_at orelse return error.InvalidData,
            .workout_id = last.id,
        };
    } else null;
    return .{ .workouts = try values.toOwnedSlice(allocator), .next = next };
}

fn lastTrackedPerformance(self: *Adapter, allocator: std.mem.Allocator, query: tracking.LastPerformanceQuery) TrackingError!tracking.LastPerformanceResult {
    var statement = try self.prepare(
        \\SELECT w.workout_id FROM tracking_workouts w
        \\WHERE w.host_scope_key = ?1 AND w.athlete_id = ?2 AND w.status = 'completed'
        \\ AND EXISTS (SELECT 1 FROM tracking_workout_exercises e WHERE e.host_scope_key = w.host_scope_key
        \\   AND e.athlete_id = w.athlete_id AND e.workout_id = w.workout_id AND e.exercise_id = ?3)
        \\ORDER BY w.completed_at DESC, w.workout_id ASC LIMIT 1
    );
    defer statement.finalize();
    try statement.bindText(1, query.scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(query.scope));
    try statement.bindText(3, query.exercise_id.bytes);
    if (!try statement.row()) return .{ .not_found = .{ .code = tracking.issue_codes.workout_not_found, .category = .not_found, .severity = .@"error", .message = "No completed performance matched the exercise." } };
    const id = tracking.Id{ .bytes = try dupeColumn(allocator, statement.raw, 0) };
    const workout = (try loadTrackedWorkout(self, allocator, query.scope, id)) orelse
        return error.InvalidData;
    return .{ .found = workout };
}

fn correctTrackedSet(self: *Adapter, allocator: std.mem.Allocator, command: tracking.CorrectSetCommand) TrackingError!tracking.CorrectionResult {
    const payload = try encodeAlloc(allocator, command);
    defer allocator.free(payload);
    try self.execute("BEGIN IMMEDIATE");
    errdefer self.execute("ROLLBACK") catch {};
    var receipt = try self.prepare("SELECT payload_json FROM tracking_correction_receipts WHERE host_scope_key = ?1 AND athlete_id = ?2 AND command_id = ?3");
    defer receipt.finalize();
    try receipt.bindText(1, command.scope.host_scope_key.bytes);
    try receipt.bindText(2, athleteKey(command.scope));
    try receipt.bindText(3, command.metadata.command_id.bytes);
    if (try receipt.row()) {
        const prior = try dupeColumn(allocator, receipt.raw, 0);
        defer allocator.free(prior);
        if (!std.mem.eql(u8, prior, payload)) {
            var issues = [1]tracking.Issue{.{ .code = tracking.issue_codes.command_payload_conflict, .category = .conflict, .severity = .@"error", .message = "The command ID was already used with another payload." }};
            const rejected = try ownRejected(allocator, .{ .command_id = command.metadata.command_id, .issues = &issues });
            try self.execute("ROLLBACK");
            return .{ .rejected = rejected.rejected };
        }
        const current = (try loadTrackedWorkout(self, allocator, command.scope, command.workout_id)) orelse return error.InvalidData;
        const owned_id = try ownId(allocator, command.metadata.command_id);
        try self.execute("COMMIT");
        return .{ .accepted = .{ .command_id = owned_id, .disposition = .replayed, .workout = current } };
    }
    if (try conflictingReceipt(self, allocator, command.scope, command.metadata.command_id)) |rejected| {
        try self.execute("ROLLBACK");
        return .{ .rejected = rejected };
    }
    const current = (try loadTrackedWorkout(self, allocator, command.scope, command.workout_id)) orelse {
        var issues = [1]tracking.Issue{.{ .code = tracking.issue_codes.workout_not_found, .category = .not_found, .severity = .@"error", .message = "No workout matched the correction." }};
        const owned = try ownRejected(allocator, .{ .command_id = command.metadata.command_id, .issues = &issues });
        try self.execute("ROLLBACK");
        return .{ .rejected = owned.rejected };
    };
    var issues: [1]tracking.Issue = undefined;
    const decision = tracking.validateCorrection(current, command, &issues) catch return error.InvalidData;
    switch (decision) {
        .rejected => |rejected| {
            const owned = try ownRejected(allocator, rejected);
            try self.execute("ROLLBACK");
            return .{ .rejected = owned.rejected };
        },
        .accepted => {},
    }
    const actuals = try encodeAlloc(allocator, command.actual_metrics);
    defer allocator.free(actuals);
    const index = findTrackedMembership(current.exercises, command.membership_id) orelse return error.InvalidData;
    const previous = for (current.exercises[index].sets) |set| {
        if (set.id.eql(command.set_id)) break set;
    } else return error.InvalidData;
    // A correction replaces performance, including side and segment evidence.
    const details = try encodeAlloc(allocator, SetLifecycle{
        .group = previous.group,
        .duplicated_from = previous.duplicated_from,
    });
    defer allocator.free(details);
    var set_update = try self.prepare(
        \\UPDATE tracking_workout_sets SET actual_metrics_json = ?1, status = ?2, recorded_at = ?3, lifecycle_json = ?9
        \\WHERE host_scope_key = ?4 AND athlete_id = ?5 AND workout_id = ?6 AND membership_id = ?7 AND set_id = ?8
    );
    defer set_update.finalize();
    try set_update.bindText(1, actuals);
    try set_update.bindText(2, setStatusText(command.status));
    try set_update.bindText(3, command.completed_at.bytes);
    try set_update.bindText(4, command.scope.host_scope_key.bytes);
    try set_update.bindText(5, athleteKey(command.scope));
    try set_update.bindText(6, command.workout_id.bytes);
    try set_update.bindText(7, command.membership_id.bytes);
    try set_update.bindText(8, command.set_id.bytes);
    try set_update.bindText(9, details);
    try set_update.done();
    var workout_update = try self.prepare("UPDATE tracking_workouts SET revision = revision + 1 WHERE host_scope_key = ?1 AND athlete_id = ?2 AND workout_id = ?3 AND revision = ?4");
    defer workout_update.finalize();
    try workout_update.bindText(1, command.scope.host_scope_key.bytes);
    try workout_update.bindText(2, athleteKey(command.scope));
    try workout_update.bindText(3, command.workout_id.bytes);
    try workout_update.bindInt(4, command.expected_revision);
    try workout_update.done();
    var insert = try self.prepare("INSERT INTO tracking_correction_receipts (host_scope_key, athlete_id, command_id, workout_id, payload_json) VALUES (?1, ?2, ?3, ?4, ?5)");
    defer insert.finalize();
    try insert.bindText(1, command.scope.host_scope_key.bytes);
    try insert.bindText(2, athleteKey(command.scope));
    try insert.bindText(3, command.metadata.command_id.bytes);
    try insert.bindText(4, command.workout_id.bytes);
    try insert.bindText(5, payload);
    try insert.done();
    const corrected = (try loadTrackedWorkout(self, allocator, command.scope, command.workout_id)) orelse return error.InvalidData;
    const owned_id = try ownId(allocator, command.metadata.command_id);
    try self.execute("COMMIT");
    return .{ .accepted = .{ .command_id = owned_id, .disposition = .applied, .workout = corrected } };
}

const ExerciseChange = union(enum) {
    add: tracking.AddExerciseCommand,
    remove: tracking.RemoveExerciseCommand,
    reorder: tracking.ReorderExerciseCommand,

    fn scope(self: ExerciseChange) tracking.Scope {
        return switch (self) {
            inline else => |command| command.scope,
        };
    }

    fn workoutId(self: ExerciseChange) tracking.Id {
        return switch (self) {
            inline else => |command| command.workout_id,
        };
    }
};

fn setChangeScope(change: tracking.SetCommand) tracking.Scope {
    return switch (change) {
        inline else => |command| command.scope,
    };
}

fn setChangeWorkoutId(change: tracking.SetCommand) tracking.Id {
    return switch (change) {
        inline else => |command| command.workout_id,
    };
}

fn setChangeCommandId(change: tracking.SetCommand) tracking.Id {
    return switch (change) {
        inline else => |command| command.metadata.command_id,
    };
}

fn changeTrackedSets(
    self: *Adapter,
    allocator: std.mem.Allocator,
    change: tracking.SetCommand,
) TrackingError!tracking.CommandResult {
    const payload = try encodeAlloc(allocator, change);
    defer allocator.free(payload);
    try self.execute("BEGIN IMMEDIATE");
    errdefer self.execute("ROLLBACK") catch {};
    const scope = setChangeScope(change);
    const workout_id = setChangeWorkoutId(change);
    const command_id = setChangeCommandId(change);

    if (try loadSetReceipt(self, allocator, scope, command_id)) |prior_payload| {
        if (!std.mem.eql(u8, prior_payload, payload)) {
            var issue: [1]tracking.Issue = .{.{
                .code = tracking.issue_codes.command_payload_conflict,
                .category = .conflict,
                .severity = .@"error",
                .message = "The command ID was already used with another payload.",
            }};
            const owned = try ownRejected(allocator, .{
                .command_id = command_id,
                .issues = &issue,
            });
            try self.execute("ROLLBACK");
            return owned;
        }
        const current = (try loadTrackedWorkout(
            self,
            allocator,
            scope,
            workout_id,
        )) orelse return error.InvalidData;
        const accepted = try ownResult(allocator, .{
            .command_id = command_id,
            .disposition = .replayed,
            .workout = current,
        });
        try self.execute("COMMIT");
        return .{ .accepted = accepted };
    }

    if (try conflictingReceipt(self, allocator, scope, command_id)) |rejected| {
        try self.execute("ROLLBACK");
        return .{ .rejected = rejected };
    }
    const workout = try loadTrackedWorkout(self, allocator, scope, workout_id);
    const result = try decideSet(allocator, workout, change);
    const proposed = switch (result) {
        .accepted => |accepted| accepted,
        .rejected => {
            try self.execute("ROLLBACK");
            return result;
        },
    };
    try persistWorkoutState(self, allocator, proposed.workout);
    const accepted = try readAccepted(self, allocator, proposed);
    try insertSetReceipt(self, scope, command_id, workout_id, payload);
    try self.execute("COMMIT");
    return .{ .accepted = accepted };
}

fn decideSet(
    allocator: std.mem.Allocator,
    workout: ?tracking.Workout,
    change: tracking.SetCommand,
) TrackingError!tracking.CommandResult {
    const workouts = if (workout) |value| &.{value} else &.{};
    const exercise_count = if (workout) |value| value.exercises.len else 0;
    var set_count: usize = 0;
    if (workout) |value| {
        const membership_id = switch (change) {
            inline else => |command| command.membership_id,
        };
        if (findTrackedMembership(value.exercises, membership_id)) |index|
            set_count = value.exercises[index].sets.len;
    }
    const exercise_storage = try allocator.alloc(
        tracking.ExerciseMembership,
        exercise_count,
    );
    const set_storage = try allocator.alloc(
        tracking.TrackedSet,
        set_count + switch (change) {
            .add, .duplicate => @as(usize, 1),
            else => 0,
        },
    );
    var issues: [1]tracking.Issue = undefined;
    const decided = tracking.applySetCommand(
        .{ .workouts = workouts },
        change,
        exercise_storage,
        set_storage,
        &issues,
    ) catch |err| switch (err) {
        error.IssueBufferTooSmall,
        error.ExerciseBufferTooSmall,
        error.SetBufferTooSmall,
        error.RevisionOverflow,
        => return error.InvalidData,
    };
    return switch (decided) {
        .accepted => decided,
        .rejected => |rejected| ownRejected(allocator, rejected),
    };
}

fn applyQuickLog(
    self: *Adapter,
    allocator: std.mem.Allocator,
    intent: QuickLogIntent,
    resolved: QuickLogResolution,
) TrackingError!tracking.CommandResult {
    if (try self.replayQuickLog(allocator, intent)) |prior| return prior;
    if (intent.workout_id) |id| if (!std.mem.eql(u8, id, resolved.workout_id.bytes)) return error.InvalidData;
    if (intent.set_id) |id| if (!std.mem.eql(u8, id, resolved.set_id.bytes)) return error.InvalidData;
    if (intent.occurred_at) |at| if (!std.mem.eql(u8, at, resolved.occurred_at.bytes)) return error.InvalidData;

    var workout = try loadTrackedWorkout(self, allocator, intent.scope, resolved.workout_id);
    var revision = resolved.expected_revision;
    var exists = false;
    if (workout) |current| {
        if (findTrackedMembership(current.exercises, resolved.membership_id)) |index| {
            const membership = current.exercises[index];
            if (intent.exercise_id) |id| {
                if (!std.mem.eql(u8, id, membership.id.bytes) and
                    !std.mem.eql(u8, id, membership.exercise_id.bytes)) return error.InvalidData;
            }
            for (membership.sets) |set| {
                if (set.id.eql(resolved.set_id)) {
                    exists = true;
                    break;
                }
            }
        }
    }
    const add: tracking.SetCommand = .{ .add = .{
        .metadata = .{ .command_id = resolved.add_command_id, .occurred_at = resolved.occurred_at },
        .scope = intent.scope,
        .workout_id = resolved.workout_id,
        .expected_revision = revision,
        .membership_id = resolved.membership_id,
        .set_id = resolved.set_id,
        .kind = .{ .bytes = "working" },
        .anchor = .end,
    } };
    if (exists and intent.set_id == null) return error.InvalidData;
    if (!exists) {
        if (resolved.add_command_id.eql(intent.command_id)) return error.InvalidData;
        if (try conflictingReceipt(self, allocator, intent.scope, resolved.add_command_id)) |conflict|
            return .{ .rejected = conflict };
        const added = try decideSet(allocator, workout, add);
        if (added == .rejected) return added;
        workout = added.accepted.workout;
        revision = added.accepted.workout.revision;
    }
    const logged = try decideSet(allocator, workout, .{ .complete = .{
        .metadata = .{ .command_id = intent.command_id, .occurred_at = resolved.occurred_at },
        .scope = intent.scope,
        .workout_id = resolved.workout_id,
        .expected_revision = revision,
        .membership_id = resolved.membership_id,
        .set_id = resolved.set_id,
        .actual_metrics = intent.actual_metrics,
        .completed_at = resolved.occurred_at,
    } });
    if (logged == .rejected) return logged;
    try persistWorkoutState(self, allocator, logged.accepted.workout);
    const accepted = try readAccepted(self, allocator, logged.accepted);
    if (!exists) {
        const payload = try encodeAlloc(allocator, add);
        defer allocator.free(payload);
        try insertSetReceipt(self, intent.scope, resolved.add_command_id, resolved.workout_id, payload);
    }
    const receipt = try encodeQuickLogReceipt(allocator, .{
        .quick_log_v1 = intent,
        .resolution = resolved,
        .workout = accepted.workout,
    });
    defer allocator.free(receipt);
    try insertSetReceipt(self, intent.scope, intent.command_id, resolved.workout_id, receipt);
    return .{ .accepted = accepted };
}

// A replay snapshot spans many rows. Size it before allocating, independently
// of the single-row command encoder's 1 MiB scratch buffer.
const max_set_receipt_bytes = 64 * 1024 * 1024;

fn setReceiptSize(size: u64) TrackingError!usize {
    if (size > max_set_receipt_bytes) return error.InvalidData;
    return @intCast(size);
}

test "set receipt storage checks the byte limit before allocation" {
    try std.testing.expectEqual(max_set_receipt_bytes - 1, try setReceiptSize(max_set_receipt_bytes - 1));
    try std.testing.expectEqual(max_set_receipt_bytes, try setReceiptSize(max_set_receipt_bytes));
    try std.testing.expectError(error.InvalidData, setReceiptSize(max_set_receipt_bytes + 1));
}

fn encodeQuickLogReceipt(
    allocator: std.mem.Allocator,
    receipt: QuickLogReceipt,
) TrackingError![]u8 {
    var scratch: [4096]u8 = undefined;
    var counter = std.Io.Writer.Discarding.init(&scratch);
    std.json.Stringify.value(receipt, .{ .emit_null_optional_fields = false }, &counter.writer) catch
        return error.InvalidData;
    const buffer = try allocator.alloc(u8, try setReceiptSize(counter.fullCount()));
    errdefer allocator.free(buffer);
    const encoded = caudex.canonical_json.encode(receipt, buffer) catch return error.InvalidData;
    if (encoded.len != buffer.len) return error.InvalidData;
    return buffer;
}

fn loadSetReceipt(
    self: *Adapter,
    allocator: std.mem.Allocator,
    scope: tracking.Scope,
    command_id: tracking.Id,
) TrackingError!?[]const u8 {
    var statement = try self.prepare(
        \\SELECT payload_json FROM tracking_set_command_receipts
        \\WHERE host_scope_key = ?1 AND athlete_id = ?2 AND command_id = ?3
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(scope));
    try statement.bindText(3, command_id.bytes);
    if (!try statement.row()) return null;
    const bytes = column(statement.raw, 0) orelse return error.InvalidData;
    _ = try setReceiptSize(bytes.len);
    return try allocator.dupe(u8, bytes);
}

fn insertSetReceipt(
    self: *Adapter,
    scope: tracking.Scope,
    command_id: tracking.Id,
    workout_id: tracking.Id,
    payload: []const u8,
) persistence.AdapterError!void {
    var statement = try self.prepare(
        \\INSERT INTO tracking_set_command_receipts
        \\  (host_scope_key, athlete_id, command_id, payload_json, workout_id)
        \\VALUES (?1, ?2, ?3, ?4, ?5)
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(scope));
    try statement.bindText(3, command_id.bytes);
    try statement.bindText(4, payload);
    try statement.bindText(5, workout_id.bytes);
    try statement.done();
}

fn findTrackedMembership(
    exercises: []const tracking.ExerciseMembership,
    membership_id: tracking.Id,
) ?usize {
    for (exercises, 0..) |membership, index| {
        if (membership.id.eql(membership_id)) return index;
    }
    return null;
}

fn changeTrackedExercises(
    self: *Adapter,
    allocator: std.mem.Allocator,
    change: ExerciseChange,
) TrackingError!tracking.CommandResult {
    const payload = try encodeAlloc(allocator, change);
    defer allocator.free(payload);
    try self.execute("BEGIN IMMEDIATE");
    errdefer self.execute("ROLLBACK") catch {};

    const command_id = exerciseChangeCommandId(change);
    if (try loadExerciseReceipt(self, allocator, change.scope(), command_id)) |prior_payload| {
        defer allocator.free(prior_payload);
        if (!std.mem.eql(u8, prior_payload, payload)) {
            var issue: [1]tracking.Issue = .{.{
                .code = tracking.issue_codes.command_payload_conflict,
                .category = .conflict,
                .severity = .@"error",
                .message = "The command ID was already used with another payload.",
            }};
            const owned = try ownRejected(allocator, .{ .command_id = command_id, .issues = &issue });
            try self.execute("ROLLBACK");
            return owned;
        }
        const current = (try loadTrackedWorkout(self, allocator, change.scope(), change.workoutId())) orelse return error.InvalidData;
        const accepted = try ownResult(allocator, .{
            .command_id = command_id,
            .disposition = .replayed,
            .workout = current,
        });
        try self.execute("COMMIT");
        return .{ .accepted = accepted };
    }

    if (try conflictingReceipt(self, allocator, change.scope(), command_id)) |rejected| {
        try self.execute("ROLLBACK");
        return .{ .rejected = rejected };
    }
    const workout = try loadTrackedWorkout(
        self,
        allocator,
        change.scope(),
        change.workoutId(),
    );
    const workouts = if (workout) |value| &.{value} else &.{};
    var catalog_storage: [1]tracking.ExerciseCatalogEntry = undefined;
    const catalog = switch (change) {
        .add => |command| blk: {
            const entry = try loadExerciseCatalogEntry(
                self,
                allocator,
                command.scope.host_scope_key,
                command.exercise_id,
            );
            if (entry) |value| {
                catalog_storage[0] = value;
                break :blk catalog_storage[0..1];
            }
            break :blk catalog_storage[0..0];
        },
        else => catalog_storage[0..0],
    };
    const existing_len = if (workout) |value| value.exercises.len else 0;
    const capacity = existing_len + switch (change) {
        .add => @as(usize, 1),
        else => 0,
    };
    const exercise_storage = try allocator.alloc(
        tracking.ExerciseMembership,
        capacity,
    );
    var issue_storage: [1]tracking.Issue = undefined;
    const decided = switch (change) {
        .add => |command| tracking.addExercise(
            .{ .workouts = workouts, .exercise_catalog = catalog },
            command,
            exercise_storage,
            &issue_storage,
        ),
        .remove => |command| tracking.removeExercise(
            .{ .workouts = workouts },
            command,
            exercise_storage,
            &issue_storage,
        ),
        .reorder => |command| tracking.reorderExercise(
            .{ .workouts = workouts },
            command,
            exercise_storage,
            &issue_storage,
        ),
    } catch |err| switch (err) {
        error.IssueBufferTooSmall,
        error.ExerciseBufferTooSmall,
        error.SetBufferTooSmall,
        error.RevisionOverflow,
        => return error.InvalidData,
    };
    const proposed = switch (decided) {
        .accepted => |accepted| accepted,
        .rejected => |rejected| {
            const owned = try ownRejected(allocator, rejected);
            try self.execute("ROLLBACK");
            return owned;
        },
    };
    try persistWorkoutState(self, allocator, proposed.workout);
    const accepted = try readAccepted(self, allocator, proposed);
    try insertExerciseReceipt(self, change.scope(), command_id, change.workoutId(), payload);
    try self.execute("COMMIT");
    return .{ .accepted = accepted };
}

fn exerciseChangeCommandId(change: ExerciseChange) tracking.Id {
    return switch (change) {
        inline else => |command| command.metadata.command_id,
    };
}

fn loadExerciseReceipt(
    self: *Adapter,
    allocator: std.mem.Allocator,
    scope: tracking.Scope,
    command_id: tracking.Id,
) TrackingError!?[]const u8 {
    var statement = try self.prepare(
        "SELECT payload_json FROM tracking_exercise_command_receipts WHERE host_scope_key = ?1 AND athlete_id = ?2 AND command_id = ?3",
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(scope));
    try statement.bindText(3, command_id.bytes);
    if (!try statement.row()) return null;
    return try dupeColumn(allocator, statement.raw, 0);
}

fn insertExerciseReceipt(
    self: *Adapter,
    scope: tracking.Scope,
    command_id: tracking.Id,
    workout_id: tracking.Id,
    payload: []const u8,
) persistence.AdapterError!void {
    var statement = try self.prepare(
        "INSERT INTO tracking_exercise_command_receipts (host_scope_key, athlete_id, command_id, payload_json, workout_id) VALUES (?1, ?2, ?3, ?4, ?5)",
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(scope));
    try statement.bindText(3, command_id.bytes);
    try statement.bindText(4, payload);
    try statement.bindText(5, workout_id.bytes);
    try statement.done();
}

fn loadExerciseCatalogEntry(
    self: *Adapter,
    allocator: std.mem.Allocator,
    host_scope_key: tracking.Id,
    exercise_id: tracking.Id,
) TrackingError!?tracking.ExerciseCatalogEntry {
    var statement = try self.prepare(
        \\SELECT archived FROM catalog
        \\WHERE host_scope_key = ?1 AND exercise_id = ?2
    );
    defer statement.finalize();
    try statement.bindText(1, host_scope_key.bytes);
    try statement.bindText(2, exercise_id.bytes);
    if (!try statement.row()) return null;
    const archived = c.sqlite3_column_int(statement.raw, 0);
    if (archived != 0 and archived != 1) return error.InvalidData;
    return .{
        .exercise_id = try ownId(allocator, exercise_id),
        .availability = if (archived == 0) .active else .archived,
    };
}

const MembershipLifecycle = struct {
    annotations: ?tracking.Annotations = null,
    substituted_from: ?tracking.Id = null,
};

const SetLifecycle = struct {
    effort: ?tracking.Effort = null,
    group: ?tracking.Group = null,
    duplicated_from: ?tracking.Id = null,
};

fn readLifecycle(comptime T: type, allocator: std.mem.Allocator, statement: Statement, index: c_int) TrackingError!?T {
    const payload = column(statement.raw, index) orelse return null;
    if (payload.len > 1024 * 1024) return error.InvalidData;
    const value = try parseColumn(T, allocator, statement.raw, index);
    if (T == tracking.Annotations) {
        if (!tracking.validAnnotations(value)) return error.InvalidData;
    } else if (T == MembershipLifecycle) {
        if (value.annotations) |annotations| if (!tracking.validAnnotations(annotations)) return error.InvalidData;
        if (value.substituted_from) |id| _ = tracking.Id.parse(id.bytes) catch return error.InvalidData;
    } else if (T == SetLifecycle) {
        if (value.effort) |effort| if (!tracking.validEffort(effort)) return error.InvalidData;
        if (value.group) |group| _ = tracking.Id.parse(group.id.bytes) catch return error.InvalidData;
        if (value.duplicated_from) |id| _ = tracking.Id.parse(id.bytes) catch return error.InvalidData;
    }
    return value;
}

fn readTiming(
    statement: Statement,
    index: c_int,
    start: tracking.Timestamp,
    end: ?tracking.Timestamp,
) TrackingError!?tracking.WorkoutTiming {
    const elapsed_type = c.sqlite3_column_type(statement.raw, index);
    const active_type = c.sqlite3_column_type(statement.raw, index + 1);
    if (elapsed_type == c.SQLITE_NULL and active_type == c.SQLITE_NULL) return null;
    if (elapsed_type != c.SQLITE_INTEGER or active_type != c.SQLITE_INTEGER) return error.InvalidData;
    const timing: tracking.WorkoutTiming = .{
        .elapsed_ms = std.math.cast(u64, c.sqlite3_column_int64(statement.raw, index)) orelse return error.InvalidData,
        .active_ms = std.math.cast(u64, c.sqlite3_column_int64(statement.raw, index + 1)) orelse return error.InvalidData,
    };
    if (!timing.valid(start, end)) return error.InvalidData;
    return timing;
}

fn bindTiming(statement: Statement, index: c_int, workout: tracking.Workout) TrackingError!void {
    if (workout.timing) |timing| {
        if (!timing.valid(workout.started_at, workout.completed_at)) return error.InvalidData;
        try statement.bindInt(index, timing.elapsed_ms);
        try statement.bindInt(index + 1, timing.active_ms);
    } else {
        try statement.bindNull(index);
        try statement.bindNull(index + 1);
    }
}

fn persistWorkoutState(
    self: *Adapter,
    allocator: std.mem.Allocator,
    workout: tracking.Workout,
) persistence.CapabilityError!void {
    const provenance = if (workout.provenance) |value| try encodeAlloc(allocator, value) else null;
    defer if (provenance) |value| allocator.free(value);
    const prescription = try encodeAlloc(allocator, workout.prescription);
    defer allocator.free(prescription);
    var update = try self.prepare(
        \\UPDATE tracking_workouts SET revision = ?1, status = ?2, completed_at = ?3,
        \\ origin = ?7, provenance_json = ?8, prescription_json = ?9, annotations_json = ?10, elapsed_ms = ?11, active_ms = ?12
        \\WHERE host_scope_key = ?4 AND athlete_id = ?5 AND workout_id = ?6
    );
    defer update.finalize();
    try update.bindInt(1, workout.revision);
    try update.bindText(2, workoutStatusText(workout.status));
    if (workout.completed_at) |ended| try update.bindText(3, ended.bytes) else try update.bindNull(3);
    try update.bindText(4, workout.scope.host_scope_key.bytes);
    try update.bindText(5, athleteKey(workout.scope));
    try update.bindText(6, workout.id.bytes);
    try update.bindText(7, workoutOriginText(workout.origin));
    if (provenance) |value| try update.bindText(8, value) else try update.bindNull(8);
    try update.bindText(9, prescription);
    const annotations = if (workout.annotations) |value| try encodeAlloc(allocator, value) else null;
    defer if (annotations) |value| allocator.free(value);
    if (annotations) |value| try update.bindText(10, value) else try update.bindNull(10);
    try bindTiming(update, 11, workout);
    try update.done();

    var delete_sets = try self.prepare(
        \\DELETE FROM tracking_workout_sets
        \\WHERE host_scope_key = ?1 AND athlete_id = ?2 AND workout_id = ?3
    );
    defer delete_sets.finalize();
    try delete_sets.bindText(1, workout.scope.host_scope_key.bytes);
    try delete_sets.bindText(2, athleteKey(workout.scope));
    try delete_sets.bindText(3, workout.id.bytes);
    try delete_sets.done();

    var delete = try self.prepare(
        \\DELETE FROM tracking_workout_exercises
        \\WHERE host_scope_key = ?1 AND athlete_id = ?2 AND workout_id = ?3
    );
    defer delete.finalize();
    try delete.bindText(1, workout.scope.host_scope_key.bytes);
    try delete.bindText(2, athleteKey(workout.scope));
    try delete.bindText(3, workout.id.bytes);
    try delete.done();

    var insert = try self.prepare(
        \\INSERT INTO tracking_workout_exercises
        \\  (host_scope_key, athlete_id, workout_id, membership_id,
        \\   exercise_id, ordinal, lifecycle_json)
        \\VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
    );
    defer insert.finalize();
    for (workout.exercises, 0..) |membership, ordinal| {
        try insert.bindText(1, workout.scope.host_scope_key.bytes);
        try insert.bindText(2, athleteKey(workout.scope));
        try insert.bindText(3, workout.id.bytes);
        try insert.bindText(4, membership.id.bytes);
        try insert.bindText(5, membership.exercise_id.bytes);
        try insert.bindInt(6, ordinal);
        const details = if (membership.annotations != null or membership.substituted_from != null)
            try encodeAlloc(allocator, MembershipLifecycle{
                .annotations = membership.annotations,
                .substituted_from = membership.substituted_from,
            })
        else
            null;
        defer if (details) |value| allocator.free(value);
        if (details) |value| try insert.bindText(7, value) else try insert.bindNull(7);
        try insert.done();
        try insert.reset();
    }

    var insert_set = try self.prepare(
        \\INSERT INTO tracking_workout_sets
        \\  (host_scope_key, athlete_id, workout_id, membership_id, set_id,
        \\   kind, target_metrics_json, actual_metrics_json, status,
        \\   recorded_at, ordinal, lifecycle_json)
        \\VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)
    );
    defer insert_set.finalize();
    for (workout.exercises) |membership| {
        for (membership.sets, 0..) |set, ordinal| {
            const targets = try encodeAlloc(allocator, set.target_metrics);
            defer allocator.free(targets);
            const actuals = try encodeAlloc(allocator, set.actual_metrics);
            defer allocator.free(actuals);
            try insert_set.bindText(1, workout.scope.host_scope_key.bytes);
            try insert_set.bindText(2, athleteKey(workout.scope));
            try insert_set.bindText(3, workout.id.bytes);
            try insert_set.bindText(4, membership.id.bytes);
            try insert_set.bindText(5, set.id.bytes);
            try insert_set.bindText(6, set.kind.bytes);
            try insert_set.bindText(7, targets);
            try insert_set.bindText(8, actuals);
            try insert_set.bindText(9, setStatusText(set.status));
            if (set.recorded_at) |recorded|
                try insert_set.bindText(10, recorded.bytes)
            else
                try insert_set.bindNull(10);
            try insert_set.bindInt(11, ordinal);
            const details = if (set.effort != null or set.group != null or set.duplicated_from != null)
                try encodeAlloc(allocator, SetLifecycle{
                    .effort = set.effort,
                    .group = set.group,
                    .duplicated_from = set.duplicated_from,
                })
            else
                null;
            defer if (details) |value| allocator.free(value);
            if (details) |value| try insert_set.bindText(12, value) else try insert_set.bindNull(12);
            try insert_set.done();
            try insert_set.reset();
        }
    }
}

fn loadTrackedWorkout(
    self: *Adapter,
    allocator: std.mem.Allocator,
    scope: tracking.Scope,
    workout_id: tracking.Id,
) TrackingError!?tracking.Workout {
    var statement = try self.prepare(
        \\SELECT revision, status, started_at, completed_at, origin,
        \\ provenance_json, prescription_json, annotations_json, elapsed_ms, active_ms
        \\FROM tracking_workouts
        \\WHERE host_scope_key = ?1 AND athlete_id = ?2 AND workout_id = ?3
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(scope));
    try statement.bindText(3, workout_id.bytes);
    if (!try statement.row()) return null;
    const revision = c.sqlite3_column_int64(statement.raw, 0);
    if (revision < 1) return error.InvalidData;
    const status = try parseWorkoutStatus(
        column(statement.raw, 1) orelse return error.InvalidData,
    );
    const started_at = tracking.Timestamp{
        .bytes = try dupeColumn(allocator, statement.raw, 2),
    };
    _ = tracking.Timestamp.parse(started_at.bytes) catch return error.InvalidData;
    const completed_bytes = column(statement.raw, 3);
    const completed_at: ?tracking.Timestamp = if (completed_bytes) |value| blk: {
        _ = tracking.Timestamp.parse(value) catch return error.InvalidData;
        break :blk .{ .bytes = try allocator.dupe(u8, value) };
    } else null;
    if (status == .completed and completed_at == null) return error.InvalidData;
    const exercises = try loadTrackedExercises(self, allocator, scope, workout_id);
    const origin = try parseWorkoutOrigin(column(statement.raw, 4) orelse return error.InvalidData);
    const provenance: ?tracking.Provenance = if (column(statement.raw, 5) != null)
        try parseColumn(tracking.Provenance, allocator, statement.raw, 5)
    else
        null;
    const prescription = try parseColumn([]const tracking.PrescribedExercise, allocator, statement.raw, 6);
    return .{
        .id = try ownId(allocator, workout_id),
        .scope = try ownScope(allocator, scope),
        .revision = @intCast(revision),
        .status = status,
        .started_at = started_at,
        .completed_at = completed_at,
        .exercises = exercises,
        .origin = origin,
        .provenance = provenance,
        .prescription = prescription,
        .annotations = try readLifecycle(tracking.Annotations, allocator, statement, 7),
        .timing = try readTiming(statement, 8, started_at, completed_at),
    };
}

fn loadTrackedExercises(
    self: *Adapter,
    allocator: std.mem.Allocator,
    scope: tracking.Scope,
    workout_id: tracking.Id,
) TrackingError![]const tracking.ExerciseMembership {
    var statement = try self.prepare(
        \\SELECT membership_id, exercise_id, lifecycle_json
        \\FROM tracking_workout_exercises
        \\WHERE host_scope_key = ?1 AND athlete_id = ?2 AND workout_id = ?3
        \\ORDER BY ordinal
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(scope));
    try statement.bindText(3, workout_id.bytes);
    var values: std.ArrayList(tracking.ExerciseMembership) = .empty;
    errdefer values.deinit(allocator);
    while (try statement.row()) {
        const membership_id = tracking.Id{
            .bytes = try dupeColumn(allocator, statement.raw, 0),
        };
        const exercise_id = tracking.Id{
            .bytes = try dupeColumn(allocator, statement.raw, 1),
        };
        _ = tracking.Id.parse(membership_id.bytes) catch return error.InvalidData;
        _ = tracking.Id.parse(exercise_id.bytes) catch return error.InvalidData;
        const details = try readLifecycle(MembershipLifecycle, allocator, statement, 2) orelse MembershipLifecycle{};
        try values.append(allocator, .{
            .annotations = details.annotations,
            .substituted_from = details.substituted_from,
            .id = membership_id,
            .exercise_id = exercise_id,
            .sets = try loadTrackedSets(
                self,
                allocator,
                scope,
                workout_id,
                membership_id,
            ),
        });
    }
    return values.toOwnedSlice(allocator);
}

fn loadTrackedSets(
    self: *Adapter,
    allocator: std.mem.Allocator,
    scope: tracking.Scope,
    workout_id: tracking.Id,
    membership_id: tracking.Id,
) TrackingError![]const tracking.TrackedSet {
    var statement = try self.prepare(
        \\SELECT set_id, kind, target_metrics_json, actual_metrics_json,
        \\       status, recorded_at, lifecycle_json
        \\FROM tracking_workout_sets
        \\WHERE host_scope_key = ?1 AND athlete_id = ?2 AND workout_id = ?3
        \\  AND membership_id = ?4
        \\ORDER BY ordinal
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(scope));
    try statement.bindText(3, workout_id.bytes);
    try statement.bindText(4, membership_id.bytes);
    var values: std.ArrayList(tracking.TrackedSet) = .empty;
    errdefer values.deinit(allocator);
    while (try statement.row()) {
        const recorded = column(statement.raw, 5);
        const details = try readLifecycle(SetLifecycle, allocator, statement, 6) orelse SetLifecycle{};
        try values.append(allocator, .{
            .effort = details.effort,
            .group = details.group,
            .duplicated_from = details.duplicated_from,
            .id = .{ .bytes = try dupeColumn(allocator, statement.raw, 0) },
            .kind = .{ .bytes = try dupeColumn(allocator, statement.raw, 1) },
            .target_metrics = try parseColumn(
                []const tracking.Metric,
                allocator,
                statement.raw,
                2,
            ),
            .actual_metrics = try parseColumn(
                []const tracking.Metric,
                allocator,
                statement.raw,
                3,
            ),
            .status = try parseSetStatus(
                column(statement.raw, 4) orelse return error.InvalidData,
            ),
            .recorded_at = if (recorded) |value|
                .{ .bytes = try allocator.dupe(u8, value) }
            else
                null,
        });
    }
    return values.toOwnedSlice(allocator);
}

fn loadStartReceipt(
    self: *Adapter,
    allocator: std.mem.Allocator,
    scope: tracking.Scope,
    command_id: tracking.Id,
) TrackingError!?tracking.StartReceipt {
    var statement = try self.prepare(
        \\SELECT command_kind, occurred_at, workout_id, started_at,
        \\       result_revision, result_status, timed_start
        \\FROM tracking_command_receipts
        \\WHERE host_scope_key = ?1 AND athlete_id = ?2 AND command_id = ?3
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(scope));
    try statement.bindText(3, command_id.bytes);
    if (!try statement.row()) return null;
    const kind = column(statement.raw, 0) orelse return error.InvalidData;
    if (!std.mem.eql(u8, kind, "start_workout")) return error.InvalidData;
    const occurred_at = tracking.Timestamp{
        .bytes = try dupeColumn(allocator, statement.raw, 1),
    };
    const workout_id = tracking.Id{
        .bytes = try dupeColumn(allocator, statement.raw, 2),
    };
    const started_at = tracking.Timestamp{
        .bytes = try dupeColumn(allocator, statement.raw, 3),
    };
    const revision = c.sqlite3_column_int64(statement.raw, 4);
    if (revision < 1) return error.InvalidData;
    const status = try parseWorkoutStatus(
        column(statement.raw, 5) orelse return error.InvalidData,
    );
    const owned_scope = try ownScope(allocator, scope);
    const owned_command_id = try ownId(allocator, command_id);
    const command: tracking.StartWorkoutCommand = .{
        .metadata = .{
            .command_id = owned_command_id,
            .occurred_at = occurred_at,
        },
        .scope = owned_scope,
        .workout_id = workout_id,
        .started_at = started_at,
    };
    return .{
        .command = command,
        .accepted = .{
            .command_id = owned_command_id,
            .disposition = .applied,
            .workout = .{
                .id = workout_id,
                .scope = owned_scope,
                .revision = @intCast(revision),
                .status = status,
                .started_at = started_at,
                .timing = switch (c.sqlite3_column_int64(statement.raw, 6)) {
                    0 => null,
                    1 => .{ .elapsed_ms = 0, .active_ms = 0 },
                    else => return error.InvalidData,
                },
            },
        },
    };
}

fn insertTrackedWorkout(
    self: *Adapter,
    allocator: std.mem.Allocator,
    workout: tracking.Workout,
) persistence.CapabilityError!void {
    const provenance = if (workout.provenance) |value| try encodeAlloc(allocator, value) else null;
    defer if (provenance) |value| allocator.free(value);
    const prescription = try encodeAlloc(allocator, workout.prescription);
    defer allocator.free(prescription);
    var statement = try self.prepare(
        \\INSERT INTO tracking_workouts
        \\  (host_scope_key, athlete_id, workout_id, revision, status,
        \\   started_at, completed_at, origin, provenance_json, prescription_json, elapsed_ms, active_ms)
        \\VALUES (?1, ?2, ?3, ?4, ?5, ?6, NULL, ?7, ?8, ?9, ?10, ?11)
    );
    defer statement.finalize();
    try statement.bindText(1, workout.scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(workout.scope));
    try statement.bindText(3, workout.id.bytes);
    try statement.bindInt(4, workout.revision);
    try statement.bindText(5, workoutStatusText(workout.status));
    try statement.bindText(6, workout.started_at.bytes);
    try statement.bindText(7, workoutOriginText(workout.origin));
    if (provenance) |value| try statement.bindText(8, value) else try statement.bindNull(8);
    try statement.bindText(9, prescription);
    try bindTiming(statement, 10, workout);
    try statement.done();
}

fn insertStartReceipt(
    self: *Adapter,
    command: tracking.StartWorkoutCommand,
    accepted: tracking.AcceptedCommand,
) persistence.AdapterError!void {
    var statement = try self.prepare(
        \\INSERT INTO tracking_command_receipts
        \\  (host_scope_key, athlete_id, command_id, command_kind, occurred_at,
        \\   workout_id, started_at, result_revision, result_status, timed_start)
        \\VALUES (?1, ?2, ?3, 'start_workout', ?4, ?5, ?6, ?7, ?8, ?9)
    );
    defer statement.finalize();
    try statement.bindText(1, command.scope.host_scope_key.bytes);
    try statement.bindText(2, athleteKey(command.scope));
    try statement.bindText(3, command.metadata.command_id.bytes);
    try statement.bindText(4, command.metadata.occurred_at.bytes);
    try statement.bindText(5, command.workout_id.bytes);
    try statement.bindText(6, command.started_at.bytes);
    try statement.bindInt(7, accepted.workout.revision);
    try statement.bindText(8, workoutStatusText(accepted.workout.status));
    if (accepted.workout.timing) |timing| {
        if (timing.elapsed_ms != 0 or timing.active_ms != 0) return error.InvalidData;
    }
    try statement.bindInt(9, @intFromBool(accepted.workout.timing != null));
    try statement.done();
}

fn ownRejected(
    allocator: std.mem.Allocator,
    rejected: tracking.RejectedCommand,
) std.mem.Allocator.Error!tracking.CommandResult {
    return .{ .rejected = .{
        .command_id = try ownId(allocator, rejected.command_id),
        .issues = try allocator.dupe(tracking.Issue, rejected.issues),
    } };
}

// Reload inside the transaction so returned state is allocator-owned, including
// nested prescription, provenance, annotations, and recorded segments.
fn readAccepted(self: *Adapter, allocator: std.mem.Allocator, proposed: tracking.AcceptedCommand) TrackingError!tracking.AcceptedCommand {
    var result = proposed;
    result.workout = try loadTrackedWorkout(self, allocator, proposed.workout.scope, proposed.workout.id) orelse return error.InvalidData;
    return ownResult(allocator, result);
}

fn ownResult(allocator: std.mem.Allocator, accepted: tracking.AcceptedCommand) std.mem.Allocator.Error!tracking.AcceptedCommand {
    return .{
        .command_id = try ownId(allocator, accepted.command_id),
        .disposition = accepted.disposition,
        .workout = accepted.workout,
        .issues = try allocator.dupe(tracking.Issue, accepted.issues),
    };
}

fn ownId(
    allocator: std.mem.Allocator,
    id: tracking.Id,
) std.mem.Allocator.Error!tracking.Id {
    return .{ .bytes = try allocator.dupe(u8, id.bytes) };
}

fn ownScope(
    allocator: std.mem.Allocator,
    scope: tracking.Scope,
) std.mem.Allocator.Error!tracking.Scope {
    return .{
        .host_scope_key = try ownId(allocator, scope.host_scope_key),
        .athlete_id = if (scope.athlete_id) |athlete|
            try ownId(allocator, athlete)
        else
            null,
    };
}

fn athleteKey(scope: tracking.Scope) []const u8 {
    return if (scope.athlete_id) |athlete| athlete.bytes else "";
}

fn workoutStatusText(status: tracking.WorkoutStatus) []const u8 {
    return switch (status) {
        .active => "active",
        .paused => "paused",
        .abandoned => "abandoned",
        .completed => "completed",
        .cancelled => "cancelled",
    };
}

fn workoutOriginText(origin: tracking.WorkoutOrigin) []const u8 {
    return switch (origin) {
        .manual => "manual",
        .template => "template",
        .recommendation => "recommendation",
    };
}

fn parseWorkoutOrigin(value: []const u8) persistence.AdapterError!tracking.WorkoutOrigin {
    if (std.mem.eql(u8, value, "manual")) return .manual;
    if (std.mem.eql(u8, value, "template")) return .template;
    if (std.mem.eql(u8, value, "recommendation")) return .recommendation;
    return error.InvalidData;
}

fn parseWorkoutStatus(value: []const u8) persistence.AdapterError!tracking.WorkoutStatus {
    if (std.mem.eql(u8, value, "active")) return .active;
    if (std.mem.eql(u8, value, "paused")) return .paused;
    if (std.mem.eql(u8, value, "abandoned")) return .abandoned;
    if (std.mem.eql(u8, value, "completed")) return .completed;
    if (std.mem.eql(u8, value, "cancelled")) return .cancelled;
    return error.InvalidData;
}

fn setStatusText(status: tracking.SetStatus) []const u8 {
    return @tagName(status);
}

fn parseSetStatus(value: []const u8) persistence.AdapterError!tracking.SetStatus {
    inline for (std.meta.fields(tracking.SetStatus)) |field| {
        if (std.mem.eql(u8, value, field.name))
            return @enumFromInt(field.value);
    }
    return error.InvalidData;
}

const Statement = struct {
    raw: *c.sqlite3_stmt,

    fn finalize(self: Statement) void {
        _ = c.sqlite3_finalize(self.raw);
    }

    fn reset(self: Statement) persistence.AdapterError!void {
        if (c.sqlite3_reset(self.raw) != c.SQLITE_OK) return error.OperationFailed;
        if (c.sqlite3_clear_bindings(self.raw) != c.SQLITE_OK)
            return error.OperationFailed;
    }

    fn bindText(
        self: Statement,
        index: c_int,
        value: []const u8,
    ) persistence.AdapterError!void {
        const status = c.sqlite3_bind_text64(
            self.raw,
            index,
            value.ptr,
            value.len,
            null,
            c.SQLITE_UTF8,
        );
        if (status != c.SQLITE_OK) return mapStatus(status);
    }

    fn bindInt(
        self: Statement,
        index: c_int,
        value: anytype,
    ) persistence.AdapterError!void {
        const signed = std.math.cast(i64, value) orelse return error.InvalidData;
        const status = c.sqlite3_bind_int64(self.raw, index, signed);
        if (status != c.SQLITE_OK) return mapStatus(status);
    }

    fn bindNull(self: Statement, index: c_int) persistence.AdapterError!void {
        const status = c.sqlite3_bind_null(self.raw, index);
        if (status != c.SQLITE_OK) return mapStatus(status);
    }

    fn row(self: Statement) persistence.AdapterError!bool {
        return switch (c.sqlite3_step(self.raw)) {
            c.SQLITE_ROW => true,
            c.SQLITE_DONE => false,
            else => |status| mapStatus(status),
        };
    }

    fn done(self: Statement) persistence.AdapterError!void {
        const status = c.sqlite3_step(self.raw);
        if (status != c.SQLITE_DONE) return mapStatus(status);
    }
};

fn loadProgramDefinitionCallback(context: *anyopaque, allocator: std.mem.Allocator, key: persistence.ProgramDefinitionKey) persistence.CapabilityError!?persistence.ProgramDefinitionRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var statement = try self.prepare(
        \\SELECT configuration_fingerprint, definition_json
        \\FROM program_definitions
        \\WHERE host_scope_key = ?1 AND definition_id = ?2 AND definition_version = ?3
    );
    defer statement.finalize();
    try statement.bindText(1, key.host_scope_key);
    try statement.bindText(2, key.definition_id);
    try statement.bindText(3, key.definition_version);
    if (!try statement.row()) return null;
    const fingerprint = column(statement.raw, 0) orelse return error.InvalidData;
    const definition = try parseColumn(persistence.canonical.ProgramDefinitionDocument, allocator, statement.raw, 1);
    if (!validProgramDefinitionKey(key, definition) or
        !std.mem.eql(u8, fingerprint, definition.configurationFingerprint)) return error.InvalidData;
    return .{
        .key = .{
            .host_scope_key = try allocator.dupe(u8, key.host_scope_key),
            .definition_id = try allocator.dupe(u8, key.definition_id),
            .definition_version = try allocator.dupe(u8, key.definition_version),
        },
        .definition = definition,
    };
}

fn putProgramDefinitionCallback(context: *anyopaque, allocator: std.mem.Allocator, record: persistence.ProgramDefinitionRecord) persistence.StateStoreError!persistence.ProgramDefinitionRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    if (!validProgramDefinitionKey(record.key, record.definition)) return error.InvalidData;
    return storeTransaction(persistence.ProgramDefinitionRecord, self, allocator, record, putProgramDefinition);
}

fn putProgramDefinition(
    self: *Adapter,
    allocator: std.mem.Allocator,
    record: persistence.ProgramDefinitionRecord,
) persistence.StateStoreError!persistence.ProgramDefinitionRecord {
    const payload = try encodeAlloc(allocator, record.definition);
    defer allocator.free(payload);
    var existing = try self.prepare(
        \\SELECT 1 FROM program_definitions
        \\WHERE host_scope_key = ?1 AND definition_id = ?2 AND definition_version = ?3
    );
    defer existing.finalize();
    try existing.bindText(1, record.key.host_scope_key);
    try existing.bindText(2, record.key.definition_id);
    try existing.bindText(3, record.key.definition_version);
    if (try existing.row()) {
        return error.Conflict;
    }
    var statement = try self.prepare(
        \\INSERT INTO program_definitions
        \\ (host_scope_key, definition_id, definition_version, configuration_fingerprint, definition_json)
        \\VALUES (?1, ?2, ?3, ?4, ?5)
    );
    defer statement.finalize();
    try statement.bindText(1, record.key.host_scope_key);
    try statement.bindText(2, record.key.definition_id);
    try statement.bindText(3, record.key.definition_version);
    try statement.bindText(4, record.definition.configurationFingerprint);
    try statement.bindText(5, payload);
    try statement.done();
    return (try loadProgramDefinitionCallback(self, allocator, record.key)) orelse error.InvalidData;
}

fn loadProgramInstanceCallback(context: *anyopaque, allocator: std.mem.Allocator, key: persistence.ProgramInstanceKey) persistence.CapabilityError!?persistence.ProgramInstanceRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var statement = try self.prepare(
        \\SELECT definition_id, definition_version, configuration_fingerprint,
        \\ planning_revision, instance_json, planning_state_json
        \\FROM program_instances
        \\WHERE host_scope_key = ?1 AND instance_id = ?2
    );
    defer statement.finalize();
    try statement.bindText(1, key.host_scope_key);
    try statement.bindText(2, key.instance_id);
    if (!try statement.row()) return null;
    const instance = try parseColumn(persistence.canonical.ProgramInstanceDocument, allocator, statement.raw, 4);
    const state: ?persistence.canonical.ProgramPlanningState = if (c.sqlite3_column_type(statement.raw, 5) == c.SQLITE_NULL)
        null
    else
        try parseColumn(persistence.canonical.ProgramPlanningState, allocator, statement.raw, 5);
    const persisted_reference: persistence.canonical.ProgramDefinitionReference = .{
        .id = column(statement.raw, 0) orelse return error.InvalidData,
        .version = column(statement.raw, 1) orelse return error.InvalidData,
        .configurationFingerprint = column(statement.raw, 2) orelse return error.InvalidData,
    };
    if (!validProgramInstanceRecord(.{ .key = key, .instance = instance, .planning_state = state }) or
        !programDefinitionReferencesEqual(persisted_reference, instance.definition)) return error.InvalidData;
    if (state) |planning_state| {
        if (c.sqlite3_column_type(statement.raw, 3) == c.SQLITE_NULL or
            c.sqlite3_column_int64(statement.raw, 3) < 0 or
            planning_state.revision != @as(u64, @intCast(c.sqlite3_column_int64(statement.raw, 3)))) return error.InvalidData;
    } else if (c.sqlite3_column_type(statement.raw, 3) != c.SQLITE_NULL) return error.InvalidData;
    return .{
        .key = .{
            .host_scope_key = try allocator.dupe(u8, key.host_scope_key),
            .instance_id = try allocator.dupe(u8, key.instance_id),
        },
        .instance = instance,
        .planning_state = state,
    };
}

fn compareAndSetProgramInstanceCallback(context: *anyopaque, allocator: std.mem.Allocator, change: persistence.CompareAndSetProgramInstance) persistence.StateStoreError!persistence.ProgramInstanceRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    if (!validProgramInstanceRecord(change.record)) return error.InvalidData;
    if (change.record.planning_state) |state| if (state.revision > std.math.maxInt(i64)) return error.InvalidData;
    if (change.expected_revision) |revision| if (revision > std.math.maxInt(i64)) return error.InvalidData;

    return storeTransaction(persistence.ProgramInstanceRecord, self, allocator, change, compareAndSetProgramInstance);
}

fn compareAndSetProgramInstance(
    self: *Adapter,
    allocator: std.mem.Allocator,
    change: persistence.CompareAndSetProgramInstance,
) persistence.StateStoreError!persistence.ProgramInstanceRecord {
    var definition_query = try self.prepare(
        \\SELECT configuration_fingerprint FROM program_definitions
        \\WHERE host_scope_key = ?1 AND definition_id = ?2 AND definition_version = ?3
    );
    defer definition_query.finalize();
    try definition_query.bindText(1, change.record.key.host_scope_key);
    try definition_query.bindText(2, change.record.instance.definition.id);
    try definition_query.bindText(3, change.record.instance.definition.version);
    if (!try definition_query.row() or
        !std.mem.eql(u8, column(definition_query.raw, 0) orelse return error.InvalidData, change.record.instance.definition.configurationFingerprint)) return error.InvalidData;

    var current_query = try self.prepare(
        \\SELECT planning_revision, definition_id, definition_version, configuration_fingerprint FROM program_instances
        \\WHERE host_scope_key = ?1 AND instance_id = ?2
    );
    defer current_query.finalize();
    try current_query.bindText(1, change.record.key.host_scope_key);
    try current_query.bindText(2, change.record.key.instance_id);
    const exists = try current_query.row();
    if (!exists) {
        if (change.expected_revision != null) {
            return error.Conflict;
        }
    } else {
        if (!std.mem.eql(u8, column(current_query.raw, 1) orelse return error.InvalidData, change.record.instance.definition.id) or
            !std.mem.eql(u8, column(current_query.raw, 2) orelse return error.InvalidData, change.record.instance.definition.version) or
            !std.mem.eql(u8, column(current_query.raw, 3) orelse return error.InvalidData, change.record.instance.definition.configurationFingerprint))
            return error.Conflict;
        const actual: u64 = if (c.sqlite3_column_type(current_query.raw, 0) == c.SQLITE_NULL)
            0
        else if (c.sqlite3_column_int64(current_query.raw, 0) < 0)
            return error.InvalidData
        else
            @intCast(c.sqlite3_column_int64(current_query.raw, 0));
        if (change.expected_revision != actual) {
            return error.Conflict;
        }
    }

    const instance_json = try encodeAlloc(allocator, change.record.instance);
    defer allocator.free(instance_json);
    const state_json: ?[]u8 = if (change.record.planning_state) |state| try encodeAlloc(allocator, state) else null;
    defer if (state_json) |payload| allocator.free(payload);
    var statement = try self.prepare(
        \\INSERT INTO program_instances
        \\ (host_scope_key, instance_id, definition_id, definition_version, configuration_fingerprint,
        \\  planning_revision, instance_json, planning_state_json)
        \\VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
        \\ON CONFLICT (host_scope_key, instance_id) DO UPDATE SET
        \\ definition_id=excluded.definition_id, definition_version=excluded.definition_version,
        \\ configuration_fingerprint=excluded.configuration_fingerprint,
        \\ planning_revision=excluded.planning_revision, instance_json=excluded.instance_json,
        \\ planning_state_json=excluded.planning_state_json
    );
    defer statement.finalize();
    try statement.bindText(1, change.record.key.host_scope_key);
    try statement.bindText(2, change.record.key.instance_id);
    try statement.bindText(3, change.record.instance.definition.id);
    try statement.bindText(4, change.record.instance.definition.version);
    try statement.bindText(5, change.record.instance.definition.configurationFingerprint);
    if (change.record.planning_state) |state| try statement.bindInt(6, state.revision) else try statement.bindNull(6);
    try statement.bindText(7, instance_json);
    if (state_json) |payload| try statement.bindText(8, payload) else try statement.bindNull(8);
    try statement.done();
    return (try loadProgramInstanceCallback(self, allocator, change.record.key)) orelse error.InvalidData;
}

fn loadProgramOccurrenceCallback(context: *anyopaque, allocator: std.mem.Allocator, key: persistence.ProgramOccurrenceKey) persistence.CapabilityError!?persistence.ProgramOccurrenceRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var statement = try self.prepare(
        \\SELECT before_revision, after_revision, occurrence_json
        \\FROM program_occurrences
        \\WHERE host_scope_key = ?1 AND instance_id = ?2 AND occurrence_id = ?3
    );
    defer statement.finalize();
    try statement.bindText(1, key.host_scope_key);
    try statement.bindText(2, key.instance_id);
    try statement.bindText(3, key.occurrence_id);
    if (!try statement.row()) return null;
    const before = c.sqlite3_column_int64(statement.raw, 0);
    const after = c.sqlite3_column_int64(statement.raw, 1);
    if (before < 0 or after < 0) return error.InvalidData;
    const occurrence = try parseColumn(persistence.canonical.ProgramOccurrenceRecord, allocator, statement.raw, 2);
    if (!validProgramOccurrenceRecord(.{ .key = key, .occurrence = occurrence }) or
        occurrence.beforeRevision != @as(u64, @intCast(before)) or
        occurrence.afterRevision != @as(u64, @intCast(after))) return error.InvalidData;
    return .{
        .key = .{
            .host_scope_key = try allocator.dupe(u8, key.host_scope_key),
            .instance_id = try allocator.dupe(u8, key.instance_id),
            .occurrence_id = try allocator.dupe(u8, key.occurrence_id),
        },
        .occurrence = occurrence,
    };
}

fn appendProgramOccurrenceCallback(context: *anyopaque, allocator: std.mem.Allocator, record: persistence.ProgramOccurrenceRecord) persistence.StateStoreError!persistence.ProgramOccurrenceRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    if (!validProgramOccurrenceRecord(record) or
        record.occurrence.beforeRevision > std.math.maxInt(i64) or
        record.occurrence.afterRevision > std.math.maxInt(i64)) return error.InvalidData;
    return storeTransaction(persistence.ProgramOccurrenceRecord, self, allocator, record, appendProgramOccurrence);
}

fn appendProgramOccurrence(
    self: *Adapter,
    allocator: std.mem.Allocator,
    record: persistence.ProgramOccurrenceRecord,
) persistence.StateStoreError!persistence.ProgramOccurrenceRecord {
    const payload = try encodeAlloc(allocator, record.occurrence);
    defer allocator.free(payload);

    var instance_query = try self.prepare(
        \\SELECT definition_id, definition_version, configuration_fingerprint
        \\FROM program_instances WHERE host_scope_key = ?1 AND instance_id = ?2
    );
    defer instance_query.finalize();
    try instance_query.bindText(1, record.key.host_scope_key);
    try instance_query.bindText(2, record.key.instance_id);
    if (!try instance_query.row()) return error.InvalidData;
    const instance_reference: persistence.canonical.ProgramDefinitionReference = .{
        .id = column(instance_query.raw, 0) orelse return error.InvalidData,
        .version = column(instance_query.raw, 1) orelse return error.InvalidData,
        .configurationFingerprint = column(instance_query.raw, 2) orelse return error.InvalidData,
    };
    if (!programDefinitionReferencesEqual(instance_reference, record.occurrence.definition)) return error.InvalidData;

    var existing = try self.prepare(
        \\SELECT 1 FROM program_occurrences
        \\WHERE host_scope_key = ?1 AND instance_id = ?2 AND occurrence_id = ?3
    );
    defer existing.finalize();
    try existing.bindText(1, record.key.host_scope_key);
    try existing.bindText(2, record.key.instance_id);
    try existing.bindText(3, record.key.occurrence_id);
    if (try existing.row()) {
        return error.Conflict;
    }

    var statement = try self.prepare(
        \\INSERT INTO program_occurrences
        \\ (host_scope_key, instance_id, occurrence_id, before_revision, after_revision, occurrence_json)
        \\VALUES (?1, ?2, ?3, ?4, ?5, ?6)
    );
    defer statement.finalize();
    try statement.bindText(1, record.key.host_scope_key);
    try statement.bindText(2, record.key.instance_id);
    try statement.bindText(3, record.key.occurrence_id);
    try statement.bindInt(4, record.occurrence.beforeRevision);
    try statement.bindInt(5, record.occurrence.afterRevision);
    try statement.bindText(6, payload);
    try statement.done();
    return (try loadProgramOccurrenceCallback(self, allocator, record.key)) orelse error.InvalidData;
}

fn validProgramDefinitionKey(key: persistence.ProgramDefinitionKey, definition: persistence.canonical.ProgramDefinitionDocument) bool {
    return key.host_scope_key.len != 0 and definition.schemaVersion == 1 and
        definition.id.len != 0 and definition.version.len != 0 and
        definition.configurationFingerprint.len != 0 and
        std.mem.eql(u8, key.definition_id, definition.id) and
        std.mem.eql(u8, key.definition_version, definition.version);
}

fn validProgramInstanceRecord(record: persistence.ProgramInstanceRecord) bool {
    if (record.key.host_scope_key.len == 0 or record.instance.schemaVersion != 1 or
        record.instance.id.len == 0 or record.instance.athleteId.len == 0 or
        !std.mem.eql(u8, record.key.instance_id, record.instance.id) or
        !validProgramDefinitionReference(record.instance.definition)) return false;
    if (record.instance.lifecycle == .active and record.planning_state == null) return false;
    if (record.planning_state) |state| return state.schemaVersion == 1 and
        std.mem.eql(u8, state.instanceId, record.instance.id) and
        programDefinitionReferencesEqual(state.definition, record.instance.definition);
    return true;
}

fn validProgramOccurrenceRecord(record: persistence.ProgramOccurrenceRecord) bool {
    const occurrence = record.occurrence;
    if (record.key.host_scope_key.len == 0 or occurrence.schemaVersion != 1 or
        occurrence.instanceId.len == 0 or occurrence.occurrenceId.len == 0 or
        occurrence.blockId.len == 0 or occurrence.roleId.len == 0 or
        !std.mem.eql(u8, record.key.instance_id, occurrence.instanceId) or
        !std.mem.eql(u8, record.key.occurrence_id, occurrence.occurrenceId) or
        !validProgramDefinitionReference(occurrence.definition)) return false;
    const expected_after = switch (occurrence.status) {
        .completed, .skipped => std.math.add(u64, occurrence.beforeRevision, 1) catch return false,
        .upcoming, .due, .overdue, .partial, .abandoned => occurrence.beforeRevision,
    };
    return occurrence.afterRevision == expected_after;
}

fn validProgramDefinitionReference(reference: persistence.canonical.ProgramDefinitionReference) bool {
    return reference.id.len != 0 and reference.version.len != 0 and reference.configurationFingerprint.len != 0;
}

fn programDefinitionReferencesEqual(left: persistence.canonical.ProgramDefinitionReference, right: persistence.canonical.ProgramDefinitionReference) bool {
    return std.mem.eql(u8, left.id, right.id) and
        std.mem.eql(u8, left.version, right.version) and
        std.mem.eql(u8, left.configurationFingerprint, right.configurationFingerprint);
}

fn loadTemplateCallback(context: *anyopaque, allocator: std.mem.Allocator, key: persistence.TemplateKey) persistence.CapabilityError!?persistence.TemplateRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var statement = try self.prepare("SELECT payload_json FROM workout_templates WHERE host_scope_key = ?1 AND template_id = ?2");
    defer statement.finalize();
    try statement.bindText(1, key.host_scope_key);
    try statement.bindText(2, key.template_id);
    if (!try statement.row()) return null;
    return .{
        .host_scope_key = try allocator.dupe(u8, key.host_scope_key),
        .template = try parseColumn(persistence.canonical.WorkoutTemplate, allocator, statement.raw, 0),
    };
}

// Construct the caller-owned result before commit so allocation or decoding
// failures cannot turn an accepted write into an apparent failure.
fn storeTransaction(
    comptime Record: type,
    self: *Adapter,
    allocator: std.mem.Allocator,
    change: anytype,
    comptime write: fn (*Adapter, std.mem.Allocator, @TypeOf(change)) persistence.StateStoreError!Record,
) persistence.StateStoreError!Record {
    try self.execute("BEGIN IMMEDIATE");
    const result = write(self, allocator, change) catch |err| {
        try rollbackIfActive(self);
        return err;
    };
    self.execute("COMMIT") catch |err| {
        try rollbackIfActive(self);
        return err;
    };
    return result;
}

fn rollbackIfActive(self: *Adapter) persistence.AdapterError!void {
    // SQLite can already have rolled back the transaction on a fatal error.
    if (c.sqlite3_get_autocommit(raw(self)) == 0) try self.execute("ROLLBACK");
}

fn putTemplateCallback(context: *anyopaque, allocator: std.mem.Allocator, change: persistence.PutTemplate) persistence.StateStoreError!persistence.TemplateRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    return storeTransaction(persistence.TemplateRecord, self, allocator, change, putTemplate);
}

fn putTemplate(
    self: *Adapter,
    allocator: std.mem.Allocator,
    change: persistence.PutTemplate,
) persistence.StateStoreError!persistence.TemplateRecord {
    var query = try self.prepare("SELECT revision FROM workout_templates WHERE host_scope_key = ?1 AND template_id = ?2");
    defer query.finalize();
    try query.bindText(1, change.record.host_scope_key);
    try query.bindText(2, change.record.template.id);
    const exists = try query.row();
    const actual: ?u64 = if (exists)
        std.math.cast(u64, c.sqlite3_column_int64(query.raw, 0)) orelse return error.InvalidData
    else
        null;
    if (actual != change.expected_revision) {
        return error.Conflict;
    }
    const payload = try encodeAlloc(allocator, change.record.template);
    defer allocator.free(payload);
    var statement = try self.prepare(
        \\INSERT INTO workout_templates (host_scope_key, template_id, revision, payload_json)
        \\VALUES (?1, ?2, ?3, ?4)
        \\ON CONFLICT (host_scope_key, template_id) DO UPDATE SET
        \\ revision = excluded.revision, payload_json = excluded.payload_json
    );
    defer statement.finalize();
    try statement.bindText(1, change.record.host_scope_key);
    try statement.bindText(2, change.record.template.id);
    try statement.bindInt(3, change.record.template.revision);
    try statement.bindText(4, payload);
    try statement.done();
    return (try loadTemplateCallback(self, allocator, .{ .host_scope_key = change.record.host_scope_key, .template_id = change.record.template.id })) orelse return error.OperationFailed;
}

fn loadRecoveryCallback(context: *anyopaque, allocator: std.mem.Allocator, key: persistence.WorkflowRecoveryKey) persistence.CapabilityError!?persistence.WorkflowRecoveryRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var statement = try self.prepare(
        \\SELECT kind, status, idempotency_key, payload_json, updated_at
        \\FROM workflow_recovery WHERE host_scope_key = ?1 AND workflow_id = ?2
    );
    defer statement.finalize();
    try statement.bindText(1, key.host_scope_key);
    try statement.bindText(2, key.workflow_id);
    if (!try statement.row()) return null;
    const status_value = column(statement.raw, 1) orelse return error.InvalidData;
    const status: persistence.WorkflowRecoveryStatus = if (std.mem.eql(u8, status_value, "pending")) .pending else if (std.mem.eql(u8, status_value, "completed")) .completed else return error.InvalidData;
    return .{
        .key = .{ .host_scope_key = try allocator.dupe(u8, key.host_scope_key), .workflow_id = try allocator.dupe(u8, key.workflow_id) },
        .kind = try dupeColumn(allocator, statement.raw, 0),
        .status = status,
        .idempotency_key = try dupeColumn(allocator, statement.raw, 2),
        .payload_json = try dupeColumn(allocator, statement.raw, 3),
        .updated_at = try dupeColumn(allocator, statement.raw, 4),
    };
}

fn putRecoveryCallback(context: *anyopaque, record: persistence.WorkflowRecoveryRecord) persistence.AdapterError!void {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var statement = try self.prepare(
        \\INSERT INTO workflow_recovery
        \\ (host_scope_key, workflow_id, kind, status, idempotency_key, payload_json, updated_at)
        \\VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
        \\ON CONFLICT (host_scope_key, workflow_id) DO UPDATE SET
        \\ kind = excluded.kind, status = excluded.status,
        \\ idempotency_key = excluded.idempotency_key,
        \\ payload_json = excluded.payload_json, updated_at = excluded.updated_at
    );
    defer statement.finalize();
    try statement.bindText(1, record.key.host_scope_key);
    try statement.bindText(2, record.key.workflow_id);
    try statement.bindText(3, record.kind);
    try statement.bindText(4, if (record.status == .pending) "pending" else "completed");
    try statement.bindText(5, record.idempotency_key);
    try statement.bindText(6, record.payload_json);
    try statement.bindText(7, record.updated_at);
    try statement.done();
}

fn appendAcceptedRecommendationCallback(context: *anyopaque, record: persistence.AcceptedRecommendationRecord) persistence.AdapterError!void {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const payload = encodeAlloc(arena.allocator(), record.result) catch return error.OperationFailed;
    var statement = try self.prepare(
        \\INSERT INTO accepted_recommendations
        \\ (host_scope_key, accepted_recommendation_id, accepted_at, result_json)
        \\VALUES (?1, ?2, ?3, ?4)
        \\ON CONFLICT (host_scope_key, accepted_recommendation_id) DO UPDATE SET
        \\ accepted_at = excluded.accepted_at, result_json = excluded.result_json
    );
    defer statement.finalize();
    try statement.bindText(1, record.host_scope_key);
    try statement.bindText(2, record.id);
    try statement.bindText(3, record.accepted_at);
    try statement.bindText(4, payload);
    try statement.done();
}

fn exportPortableCallback(context: *anyopaque, allocator: std.mem.Allocator, query: persistence.PortableExportQuery) persistence.CapabilityError!portable.Document {
    const self: *Adapter = @ptrCast(@alignCast(context));
    _ = tracking.Timestamp.parse(query.exported_at) catch return error.InvalidData;

    var catalog_references: std.ArrayList(portable.CatalogReference) = .empty;
    {
        var statement = try self.prepare("SELECT exercise_id, catalog_id, catalog_version FROM portable_catalog_references WHERE host_scope_key = ?1 ORDER BY exercise_id");
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) try catalog_references.append(allocator, .{
            .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
            .exerciseId = try dupeColumn(allocator, statement.raw, 0),
            .catalogId = if (column(statement.raw, 1)) |value| try allocator.dupe(u8, value) else null,
            .catalogVersion = if (column(statement.raw, 2)) |value| try allocator.dupe(u8, value) else null,
        });
    }
    var custom_exercises: std.ArrayList(portable.CustomExerciseRecord) = .empty;
    var catalog_entries: std.ArrayList(tracking.ExerciseCatalogEntry) = .empty;
    {
        var statement = try self.prepare("SELECT exercise_id, payload, archived FROM catalog WHERE host_scope_key = ?1 ORDER BY exercise_id");
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) {
            const exercise = try parseColumn(persistence.canonical.Exercise, allocator, statement.raw, 1);
            try custom_exercises.append(allocator, .{ .hostScopeKey = try allocator.dupe(u8, query.host_scope_key), .exercise = exercise });
            try catalog_entries.append(allocator, .{
                .exercise_id = .{ .bytes = try dupeColumn(allocator, statement.raw, 0) },
                .availability = if (c.sqlite3_column_int(statement.raw, 2) == 0) .active else .archived,
            });
        }
    }

    var templates: std.ArrayList(portable.TemplateRecord) = .empty;
    {
        var statement = try self.prepare("SELECT payload_json FROM workout_templates WHERE host_scope_key = ?1 ORDER BY template_id");
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) try templates.append(allocator, .{
            .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
            .template = try parseColumn(persistence.canonical.WorkoutTemplate, allocator, statement.raw, 0),
        });
    }

    var athlete_profiles: std.ArrayList(portable.AthleteProfileRecord) = .empty;
    {
        var statement = try self.prepare(
            "SELECT athlete_profile_id, profile_json, revision, fingerprint FROM athlete_profiles WHERE host_scope_key = ?1 ORDER BY athlete_profile_id",
        );
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) {
            const id = column(statement.raw, 0) orelse return error.InvalidData;
            const json = column(statement.raw, 1) orelse return error.InvalidData;
            const revision = c.sqlite3_column_int64(statement.raw, 2);
            if (revision <= 0 or !std.mem.eql(u8, column(statement.raw, 3) orelse return error.InvalidData, &athleteProfileFingerprint(json))) return error.InvalidData;
            const profile = try parseColumn(persistence.canonical.AthleteProfile, allocator, statement.raw, 1);
            if (!std.mem.eql(u8, profile.id, id) or profile.revision != @as(u64, @intCast(revision))) return error.InvalidData;
            try athlete_profiles.append(allocator, .{
                .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
                .profile = profile,
            });
        }
    }

    var program_definitions: std.ArrayList(portable.ProgramDefinitionRecord) = .empty;
    {
        var statement = try self.prepare(
            \\SELECT definition_id, definition_version, configuration_fingerprint, definition_json
            \\FROM program_definitions WHERE host_scope_key = ?1
            \\ORDER BY definition_id, definition_version
        );
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) {
            const definition = try parseColumn(persistence.canonical.ProgramDefinitionDocument, allocator, statement.raw, 3);
            const key: persistence.ProgramDefinitionKey = .{
                .host_scope_key = query.host_scope_key,
                .definition_id = column(statement.raw, 0) orelse return error.InvalidData,
                .definition_version = column(statement.raw, 1) orelse return error.InvalidData,
            };
            if (!validProgramDefinitionKey(key, definition) or
                !std.mem.eql(u8, column(statement.raw, 2) orelse return error.InvalidData, definition.configurationFingerprint)) return error.InvalidData;
            try program_definitions.append(allocator, .{
                .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
                .definition = definition,
            });
        }
    }

    var program_instances: std.ArrayList(portable.ProgramInstanceRecord) = .empty;
    {
        var statement = try self.prepare(
            \\SELECT instance_id, definition_id, definition_version, configuration_fingerprint,
            \\ planning_revision, instance_json, planning_state_json
            \\FROM program_instances WHERE host_scope_key = ?1
            \\ORDER BY instance_id
        );
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) {
            const instance = try parseColumn(persistence.canonical.ProgramInstanceDocument, allocator, statement.raw, 5);
            const planning_state: ?persistence.canonical.ProgramPlanningState = if (c.sqlite3_column_type(statement.raw, 6) == c.SQLITE_NULL)
                null
            else
                try parseColumn(persistence.canonical.ProgramPlanningState, allocator, statement.raw, 6);
            const record: persistence.ProgramInstanceRecord = .{
                .key = .{
                    .host_scope_key = query.host_scope_key,
                    .instance_id = column(statement.raw, 0) orelse return error.InvalidData,
                },
                .instance = instance,
                .planning_state = planning_state,
            };
            const persisted_reference: persistence.canonical.ProgramDefinitionReference = .{
                .id = column(statement.raw, 1) orelse return error.InvalidData,
                .version = column(statement.raw, 2) orelse return error.InvalidData,
                .configurationFingerprint = column(statement.raw, 3) orelse return error.InvalidData,
            };
            if (!validProgramInstanceRecord(record) or !programDefinitionReferencesEqual(persisted_reference, instance.definition)) return error.InvalidData;
            if (planning_state) |state| {
                if (c.sqlite3_column_type(statement.raw, 4) == c.SQLITE_NULL or c.sqlite3_column_int64(statement.raw, 4) < 0 or
                    state.revision != @as(u64, @intCast(c.sqlite3_column_int64(statement.raw, 4)))) return error.InvalidData;
            } else if (c.sqlite3_column_type(statement.raw, 4) != c.SQLITE_NULL) return error.InvalidData;
            try program_instances.append(allocator, .{
                .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
                .instance = instance,
                .planningState = planning_state,
            });
        }
    }

    var program_occurrences: std.ArrayList(portable.ProgramOccurrenceRecord) = .empty;
    {
        var statement = try self.prepare(
            \\SELECT instance_id, occurrence_id, before_revision, after_revision, occurrence_json
            \\FROM program_occurrences WHERE host_scope_key = ?1
            \\ORDER BY instance_id, occurrence_id
        );
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) {
            const occurrence = try parseColumn(persistence.canonical.ProgramOccurrenceRecord, allocator, statement.raw, 4);
            const record: persistence.ProgramOccurrenceRecord = .{
                .key = .{
                    .host_scope_key = query.host_scope_key,
                    .instance_id = column(statement.raw, 0) orelse return error.InvalidData,
                    .occurrence_id = column(statement.raw, 1) orelse return error.InvalidData,
                },
                .occurrence = occurrence,
            };
            if (c.sqlite3_column_int64(statement.raw, 2) < 0 or c.sqlite3_column_int64(statement.raw, 3) < 0 or
                !validProgramOccurrenceRecord(record) or
                occurrence.beforeRevision != @as(u64, @intCast(c.sqlite3_column_int64(statement.raw, 2))) or
                occurrence.afterRevision != @as(u64, @intCast(c.sqlite3_column_int64(statement.raw, 3)))) return error.InvalidData;
            try program_occurrences.append(allocator, .{
                .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
                .occurrence = occurrence,
            });
        }
    }

    var active: std.ArrayList(portable.ActiveWorkoutRecord) = .empty;
    {
        var statement = try self.prepare(
            \\SELECT athlete_id, workout_id FROM tracking_workouts
            \\WHERE host_scope_key = ?1 AND status IN ('active', 'paused')
            \\ORDER BY athlete_id, workout_id
        );
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) {
            const athlete = try dupeColumn(allocator, statement.raw, 0);
            const workout_id = try dupeColumn(allocator, statement.raw, 1);
            const scope: tracking.Scope = .{
                .host_scope_key = tracking.Id.parse(query.host_scope_key) catch return error.InvalidData,
                .athlete_id = if (athlete.len == 0) null else tracking.Id.parse(athlete) catch return error.InvalidData,
            };
            const workout = (try loadTrackedWorkout(self, allocator, scope, tracking.Id.parse(workout_id) catch return error.InvalidData)) orelse return error.InvalidData;
            const snapshot = try portableSnapshotForWorkout(self, allocator, workout, catalog_entries.items);
            try active.append(allocator, .{
                .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
                .athleteId = if (athlete.len == 0) null else athlete,
                .workoutId = workout_id,
                .snapshot = snapshot,
            });
        }
    }

    var completed: std.ArrayList(portable.CompletedWorkoutRecord) = .empty;
    {
        var statement = try self.prepare("SELECT payload, elapsed_ms, active_ms FROM history WHERE host_scope_key = ?1 ORDER BY workout_id");
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) {
            const workout = try parseColumn(persistence.canonical.CompletedWorkout, allocator, statement.raw, 0);
            const timing = try readTiming(statement, 1, .{ .bytes = workout.startedAt }, .{ .bytes = workout.completedAt });
            try completed.append(allocator, .{
                .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
                .workout = workout,
                .timing = if (timing) |t| .{ .elapsedMs = t.elapsed_ms, .activeMs = t.active_ms } else null,
            });
        }
    }

    var accepted: std.ArrayList(portable.AcceptedRecommendationRecord) = .empty;
    {
        var statement = try self.prepare("SELECT accepted_recommendation_id, accepted_at, result_json FROM accepted_recommendations WHERE host_scope_key = ?1 ORDER BY accepted_recommendation_id");
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) try accepted.append(allocator, .{
            .id = try dupeColumn(allocator, statement.raw, 0),
            .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
            .acceptedAt = try dupeColumn(allocator, statement.raw, 1),
            .result = try parseColumn(persistence.canonical.RecommendationResult, allocator, statement.raw, 2),
        });
    }

    var accepted_programs: std.ArrayList(portable.AcceptedProgramRecommendationRecord) = .empty;
    {
        var statement = try self.prepare("SELECT accepted_recommendation_id, accepted_at, result_json FROM accepted_program_recommendations WHERE host_scope_key = ?1 ORDER BY accepted_recommendation_id");
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) try accepted_programs.append(allocator, .{
            .id = try dupeColumn(allocator, statement.raw, 0),
            .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
            .acceptedAt = try dupeColumn(allocator, statement.raw, 1),
            .result = try parseColumn(persistence.canonical.ProgramRecommendationResult, allocator, statement.raw, 2),
        });
    }

    var states: std.ArrayList(portable.MethodologyStateRecord) = .empty;
    {
        var statement = try self.prepare("SELECT methodology_id, methodology_version, state_json, revision, updated_at FROM methodology_state WHERE host_scope_key = ?1 ORDER BY methodology_id");
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) try states.append(allocator, .{
            .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
            .methodologyId = try dupeColumn(allocator, statement.raw, 0),
            .methodologyVersion = try dupeColumn(allocator, statement.raw, 1),
            .state = try parseColumn(persistence.canonical.MethodologyState, allocator, statement.raw, 2),
            .revision = try std.fmt.allocPrint(allocator, "{d}", .{c.sqlite3_column_int64(statement.raw, 3)}),
            .updatedAt = try dupeColumn(allocator, statement.raw, 4),
        });
    }

    var progression_states: std.ArrayList(portable.ProgressionStateRecord) = .empty;
    {
        var statement = try self.prepare("SELECT state_id, progression_id, progression_version, state_json, revision, updated_at FROM progression_state WHERE host_scope_key = ?1 ORDER BY state_id");
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) try progression_states.append(allocator, .{
            .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
            .stateId = try dupeColumn(allocator, statement.raw, 0),
            .progressionId = try dupeColumn(allocator, statement.raw, 1),
            .progressionVersion = try dupeColumn(allocator, statement.raw, 2),
            .state = try parseColumn(persistence.canonical.MethodologyState, allocator, statement.raw, 3),
            .revision = try dupeColumn(allocator, statement.raw, 4),
            .updatedAt = try dupeColumn(allocator, statement.raw, 5),
        });
    }

    var program_states: std.ArrayList(portable.ProgramStateRecord) = .empty;
    {
        var statement = try self.prepare("SELECT program_id, strategy_id, strategy_version, state_json, revision, updated_at FROM program_state WHERE host_scope_key = ?1 ORDER BY program_id");
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) try program_states.append(allocator, .{
            .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
            .programId = try dupeColumn(allocator, statement.raw, 0),
            .strategyId = try dupeColumn(allocator, statement.raw, 1),
            .strategyVersion = try dupeColumn(allocator, statement.raw, 2),
            .state = try parseColumn(persistence.canonical.ProgramState, allocator, statement.raw, 3),
            .revision = try dupeColumn(allocator, statement.raw, 4),
            .updatedAt = try dupeColumn(allocator, statement.raw, 5),
        });
    }

    var recovery: std.ArrayList(portable.WorkflowRecoveryRecord) = .empty;
    {
        var statement = try self.prepare("SELECT workflow_id, kind, status, idempotency_key, payload_json, updated_at FROM workflow_recovery WHERE host_scope_key = ?1 ORDER BY workflow_id");
        defer statement.finalize();
        try statement.bindText(1, query.host_scope_key);
        while (try statement.row()) {
            const status = column(statement.raw, 2) orelse return error.InvalidData;
            try recovery.append(allocator, .{
                .hostScopeKey = try allocator.dupe(u8, query.host_scope_key),
                .workflowId = try dupeColumn(allocator, statement.raw, 0),
                .kind = try dupeColumn(allocator, statement.raw, 1),
                .status = if (std.mem.eql(u8, status, "pending")) .pending else if (std.mem.eql(u8, status, "completed")) .completed else return error.InvalidData,
                .idempotencyKey = try dupeColumn(allocator, statement.raw, 3),
                .payload = std.json.parseFromSliceLeaky(std.json.Value, allocator, column(statement.raw, 4) orelse return error.InvalidData, .{ .allocate = .alloc_always }) catch return error.InvalidData,
                .updatedAt = try dupeColumn(allocator, statement.raw, 5),
            });
        }
    }

    const document: portable.Document = .{
        .schemaVersion = portable.schema_version,
        .exportedAt = try allocator.dupe(u8, query.exported_at),
        .catalogReferences = try catalog_references.toOwnedSlice(allocator),
        .customExercises = try custom_exercises.toOwnedSlice(allocator),
        .templates = try templates.toOwnedSlice(allocator),
        .athleteProfiles = try athlete_profiles.toOwnedSlice(allocator),
        .programDefinitions = try program_definitions.toOwnedSlice(allocator),
        .programInstances = try program_instances.toOwnedSlice(allocator),
        .programOccurrences = try program_occurrences.toOwnedSlice(allocator),
        .activeWorkouts = try active.toOwnedSlice(allocator),
        .completedWorkouts = try completed.toOwnedSlice(allocator),
        .acceptedRecommendations = try accepted.toOwnedSlice(allocator),
        .acceptedProgramRecommendations = try accepted_programs.toOwnedSlice(allocator),
        .methodologyStates = try states.toOwnedSlice(allocator),
        .progressionStates = try progression_states.toOwnedSlice(allocator),
        .programStates = try program_states.toOwnedSlice(allocator),
        .workflowRecovery = try recovery.toOwnedSlice(allocator),
    };
    portable.validateDocumentBounds(document) catch return error.InvalidData;
    const encoded_check = try allocator.alloc(u8, portable.max_input_bytes);
    _ = portable.encode(document, encoded_check) catch return error.InvalidData;
    return document;
}

fn portableSnapshotForWorkout(self: *Adapter, allocator: std.mem.Allocator, workout: tracking.Workout, catalog: []const tracking.ExerciseCatalogEntry) persistence.CapabilityError!tracking_protocol.TrackingSnapshot {
    var receipts: std.ArrayList(tracking.StartReceipt) = .empty;
    var receipt_query = try self.prepare(
        \\SELECT command_id FROM tracking_command_receipts
        \\WHERE host_scope_key = ?1 AND athlete_id = ?2 AND workout_id = ?3
        \\ORDER BY command_id
    );
    defer receipt_query.finalize();
    try receipt_query.bindText(1, workout.scope.host_scope_key.bytes);
    try receipt_query.bindText(2, athleteKey(workout.scope));
    try receipt_query.bindText(3, workout.id.bytes);
    while (try receipt_query.row()) {
        const command_id = tracking.Id.parse(column(receipt_query.raw, 0) orelse return error.InvalidData) catch return error.InvalidData;
        try receipts.append(allocator, (try loadStartReceipt(self, allocator, workout.scope, command_id)) orelse return error.InvalidData);
    }
    var set_count: usize = 0;
    var metric_count: usize = 0;
    var segment_count: usize = 0;
    for (workout.exercises) |exercise| for (exercise.sets) |set| {
        set_count = std.math.add(usize, set_count, 1) catch return error.InvalidData;
        metric_count = checkedMetricCount(
            metric_count,
            set.target_metrics.len,
            set.actual_metrics.len,
        ) catch return error.InvalidData;
        if (set.effort) |effort| {
            segment_count = std.math.add(usize, segment_count, effort.segments.len) catch return error.InvalidData;
            for (effort.segments) |segment|
                metric_count = std.math.add(usize, metric_count, segment.actual_metrics.len) catch return error.InvalidData;
        }
    };
    var prescription_set_count: usize = 0;
    var tag_count: usize = 0;
    for (workout.prescription) |exercise| {
        prescription_set_count = std.math.add(usize, prescription_set_count, exercise.sets.len) catch return error.InvalidData;
        tag_count = std.math.add(usize, tag_count, exercise.tags.len) catch return error.InvalidData;
        for (exercise.sets) |set| metric_count = std.math.add(usize, metric_count, set.target_metrics.len) catch return error.InvalidData;
    }
    return tracking_protocol.snapshotFromDomain(.{
        .workouts = &.{workout},
        .start_receipts = receipts.items,
        .exercise_catalog = catalog,
    }, .{
        .workouts = try allocator.alloc(tracking_protocol.TrackedWorkout, 1),
        .receipts = try allocator.alloc(tracking_protocol.StartReceipt, receipts.items.len),
        .exercises = try allocator.alloc(tracking_protocol.ExerciseMembership, workout.exercises.len),
        .sets = try allocator.alloc(tracking_protocol.TrackedSet, set_count),
        .segments = try allocator.alloc(tracking_protocol.Segment, segment_count),
        .metrics = try allocator.alloc(persistence.canonical.Metric, metric_count),
        .amountBytes = try allocator.alloc([64]u8, metric_count),
        .prescription_exercises = try allocator.alloc(tracking_protocol.PrescribedExercise, workout.prescription.len),
        .prescription_sets = try allocator.alloc(tracking_protocol.PrescribedSet, prescription_set_count),
        .tags = try allocator.alloc([]const u8, tag_count),
        .catalog = try allocator.alloc(tracking_protocol.ExerciseCatalogEntry, catalog.len),
    }) catch return error.InvalidData;
}

fn importPortableCallback(context: *anyopaque, allocator: std.mem.Allocator, request: portable.ImportRequest) persistence.CapabilityError!portable.ImportPlan {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var issues = try allocator.alloc(portable.Issue, portable.max_issues);
    const encoded_check = try allocator.alloc(u8, portable.max_input_bytes);
    _ = portable.encode(request.document, encoded_check) catch {
        issues[0] = .{ .code = "portable.byte_limit_exceeded", .path = "/document", .message = "The portable document exceeds the 4 MiB encoded limit.", .severity = .@"error" };
        return .{ .valid = false, .dryRun = request.dryRun, .mode = request.mode, .conflictPolicy = request.conflictPolicy, .counts = .{
            .catalogReferences = request.document.catalogReferences.len,
            .customExercises = request.document.customExercises.len,
            .templates = request.document.templates.len,
            .athleteProfiles = request.document.athleteProfiles.len,
            .programDefinitions = request.document.programDefinitions.len,
            .programInstances = request.document.programInstances.len,
            .programOccurrences = request.document.programOccurrences.len,
            .activeWorkouts = request.document.activeWorkouts.len,
            .completedWorkouts = request.document.completedWorkouts.len,
            .acceptedRecommendations = request.document.acceptedRecommendations.len,
            .acceptedProgramRecommendations = request.document.acceptedProgramRecommendations.len,
            .methodologyStates = request.document.methodologyStates.len,
            .progressionStates = request.document.progressionStates.len,
            .programStates = request.document.programStates.len,
            .workflowRecovery = request.document.workflowRecovery.len,
        }, .issues = issues[0..1] };
    };
    var plan = portable.planImport(request, issues) catch return error.InvalidData;
    if (!plan.valid) return plan;
    for (request.document.methodologyStates) |record| {
        _ = std.fmt.parseInt(u64, record.revision, 10) catch {
            issues[0] = .{ .code = "portable.revision_unsupported", .path = "/document/methodologyStates", .message = "SQLite requires portable methodology-state revisions to be unsigned decimal integers.", .severity = .@"error" };
            plan.valid = false;
            plan.issues = issues[0..1];
            return plan;
        };
    }

    try self.execute("BEGIN IMMEDIATE");
    errdefer self.execute("ROLLBACK") catch {};
    if (request.mode == .replace) try deletePortableScopes(self, allocator, request.document);

    var issue_count: usize = 0;
    if (request.mode == .merge and request.conflictPolicy == .reject) {
        issue_count = try appendPortableConflicts(self, request.document, issues);
        if (issue_count != 0) {
            try self.execute("ROLLBACK");
            plan.valid = false;
            plan.issues = issues[0..issue_count];
            return plan;
        }
    }
    if (request.dryRun) {
        try self.execute("ROLLBACK");
        return plan;
    }

    for (request.document.catalogReferences) |record| {
        const exists = try portableRecordExists(self, "SELECT 1 FROM portable_catalog_references WHERE host_scope_key=?1 AND exercise_id=?2", record.hostScopeKey, record.exerciseId);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        var statement = try self.prepare("INSERT INTO portable_catalog_references (host_scope_key, exercise_id, catalog_id, catalog_version) VALUES (?1, ?2, ?3, ?4) ON CONFLICT (host_scope_key, exercise_id) DO UPDATE SET catalog_id=excluded.catalog_id, catalog_version=excluded.catalog_version");
        defer statement.finalize();
        try statement.bindText(1, record.hostScopeKey);
        try statement.bindText(2, record.exerciseId);
        if (record.catalogId) |value| try statement.bindText(3, value) else try statement.bindNull(3);
        if (record.catalogVersion) |value| try statement.bindText(4, value) else try statement.bindNull(4);
        try statement.done();
    }

    for (request.document.customExercises) |record| {
        const exists = try portableRecordExists(self, "SELECT 1 FROM catalog WHERE host_scope_key = ?1 AND exercise_id = ?2", record.hostScopeKey, record.exercise.id);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        try upsertPortableExercise(self, allocator, record, request.document.exportedAt);
    }
    for (request.document.templates) |record| {
        const exists = try portableRecordExists(self, "SELECT 1 FROM workout_templates WHERE host_scope_key = ?1 AND template_id = ?2", record.hostScopeKey, record.template.id);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        const payload = try encodeAlloc(allocator, record.template);
        defer allocator.free(payload);
        var statement = try self.prepare("INSERT INTO workout_templates (host_scope_key, template_id, revision, payload_json) VALUES (?1, ?2, ?3, ?4) ON CONFLICT (host_scope_key, template_id) DO UPDATE SET revision=excluded.revision, payload_json=excluded.payload_json");
        defer statement.finalize();
        try statement.bindText(1, record.hostScopeKey);
        try statement.bindText(2, record.template.id);
        try statement.bindInt(3, record.template.revision);
        try statement.bindText(4, payload);
        try statement.done();
    }
    for (request.document.athleteProfiles) |record| {
        if (record.profile.revision > std.math.maxInt(i64)) return error.InvalidData;
        const exists = try portableRecordExists(self, "SELECT 1 FROM athlete_profiles WHERE host_scope_key = ?1 AND athlete_profile_id = ?2", record.hostScopeKey, record.profile.id);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        const profile_json = try encodeAlloc(allocator, record.profile);
        defer allocator.free(profile_json);
        const fingerprint = athleteProfileFingerprint(profile_json);
        var statement = try self.prepare(
            \\INSERT INTO athlete_profiles
            \\  (host_scope_key, athlete_profile_id, profile_json, revision, fingerprint, updated_at)
            \\VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            \\ON CONFLICT (host_scope_key, athlete_profile_id) DO UPDATE SET
            \\  profile_json = excluded.profile_json,
            \\  revision = excluded.revision,
            \\  fingerprint = excluded.fingerprint,
            \\  updated_at = excluded.updated_at
        );
        defer statement.finalize();
        try statement.bindText(1, record.hostScopeKey);
        try statement.bindText(2, record.profile.id);
        try statement.bindText(3, profile_json);
        try statement.bindInt(4, record.profile.revision);
        try statement.bindText(5, &fingerprint);
        try statement.bindText(6, request.document.exportedAt);
        try statement.done();
    }
    for (request.document.programDefinitions) |record| {
        const key: persistence.ProgramDefinitionKey = .{
            .host_scope_key = record.hostScopeKey,
            .definition_id = record.definition.id,
            .definition_version = record.definition.version,
        };
        if (!validProgramDefinitionKey(key, record.definition)) return error.InvalidData;
        const definition_json = try encodeAlloc(allocator, record.definition);
        defer allocator.free(definition_json);
        var existing_query = try self.prepare(
            \\SELECT configuration_fingerprint, definition_json FROM program_definitions
            \\WHERE host_scope_key=?1 AND definition_id=?2 AND definition_version=?3
        );
        defer existing_query.finalize();
        try existing_query.bindText(1, record.hostScopeKey);
        try existing_query.bindText(2, record.definition.id);
        try existing_query.bindText(3, record.definition.version);
        if (try existing_query.row()) {
            if (request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
            if (!std.mem.eql(u8, column(existing_query.raw, 0) orelse return error.InvalidData, record.definition.configurationFingerprint) or
                !std.mem.eql(u8, column(existing_query.raw, 1) orelse return error.InvalidData, definition_json))
                return error.InvalidData;
            continue;
        }
        var statement = try self.prepare(
            \\INSERT INTO program_definitions
            \\ (host_scope_key, definition_id, definition_version, configuration_fingerprint, definition_json)
            \\VALUES (?1, ?2, ?3, ?4, ?5)
        );
        defer statement.finalize();
        try statement.bindText(1, record.hostScopeKey);
        try statement.bindText(2, record.definition.id);
        try statement.bindText(3, record.definition.version);
        try statement.bindText(4, record.definition.configurationFingerprint);
        try statement.bindText(5, definition_json);
        try statement.done();
    }
    for (request.document.programInstances) |record| {
        const persistence_record: persistence.ProgramInstanceRecord = .{
            .key = .{ .host_scope_key = record.hostScopeKey, .instance_id = record.instance.id },
            .instance = record.instance,
            .planning_state = record.planningState,
        };
        if (!validProgramInstanceRecord(persistence_record)) return error.InvalidData;
        if (record.planningState) |state| if (state.revision > std.math.maxInt(i64)) return error.InvalidData;
        const exists = try portableRecordExists(
            self,
            "SELECT 1 FROM program_instances WHERE host_scope_key=?1 AND instance_id=?2",
            record.hostScopeKey,
            record.instance.id,
        );
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        if (!try portableProgramDefinitionMatches(self, record.hostScopeKey, record.instance.definition)) return error.InvalidData;
        const instance_json = try encodeAlloc(allocator, record.instance);
        defer allocator.free(instance_json);
        const state_json: ?[]u8 = if (record.planningState) |state| try encodeAlloc(allocator, state) else null;
        defer if (state_json) |payload| allocator.free(payload);
        var statement = try self.prepare(
            \\INSERT INTO program_instances
            \\ (host_scope_key, instance_id, definition_id, definition_version, configuration_fingerprint,
            \\  planning_revision, instance_json, planning_state_json)
            \\VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
            \\ON CONFLICT (host_scope_key, instance_id) DO UPDATE SET
            \\ definition_id=excluded.definition_id, definition_version=excluded.definition_version,
            \\ configuration_fingerprint=excluded.configuration_fingerprint,
            \\ planning_revision=excluded.planning_revision, instance_json=excluded.instance_json,
            \\ planning_state_json=excluded.planning_state_json
        );
        defer statement.finalize();
        try statement.bindText(1, record.hostScopeKey);
        try statement.bindText(2, record.instance.id);
        try statement.bindText(3, record.instance.definition.id);
        try statement.bindText(4, record.instance.definition.version);
        try statement.bindText(5, record.instance.definition.configurationFingerprint);
        if (record.planningState) |state| try statement.bindInt(6, state.revision) else try statement.bindNull(6);
        try statement.bindText(7, instance_json);
        if (state_json) |payload| try statement.bindText(8, payload) else try statement.bindNull(8);
        try statement.done();
    }
    for (request.document.programOccurrences) |record| {
        const persistence_record: persistence.ProgramOccurrenceRecord = .{
            .key = .{
                .host_scope_key = record.hostScopeKey,
                .instance_id = record.occurrence.instanceId,
                .occurrence_id = record.occurrence.occurrenceId,
            },
            .occurrence = record.occurrence,
        };
        if (!validProgramOccurrenceRecord(persistence_record) or
            record.occurrence.beforeRevision > std.math.maxInt(i64) or
            record.occurrence.afterRevision > std.math.maxInt(i64)) return error.InvalidData;
        const exists = try portableRecordExists3(
            self,
            "SELECT 1 FROM program_occurrences WHERE host_scope_key=?1 AND instance_id=?2 AND occurrence_id=?3",
            record.hostScopeKey,
            record.occurrence.instanceId,
            record.occurrence.occurrenceId,
        );
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        if (!try portableProgramInstanceMatches(self, record.hostScopeKey, record.occurrence.instanceId, record.occurrence.definition)) return error.InvalidData;
        const occurrence_json = try encodeAlloc(allocator, record.occurrence);
        defer allocator.free(occurrence_json);
        var statement = try self.prepare(
            \\INSERT INTO program_occurrences
            \\ (host_scope_key, instance_id, occurrence_id, before_revision, after_revision, occurrence_json)
            \\VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            \\ON CONFLICT (host_scope_key, instance_id, occurrence_id) DO UPDATE SET
            \\ before_revision=excluded.before_revision, after_revision=excluded.after_revision,
            \\ occurrence_json=excluded.occurrence_json
        );
        defer statement.finalize();
        try statement.bindText(1, record.hostScopeKey);
        try statement.bindText(2, record.occurrence.instanceId);
        try statement.bindText(3, record.occurrence.occurrenceId);
        try statement.bindInt(4, record.occurrence.beforeRevision);
        try statement.bindInt(5, record.occurrence.afterRevision);
        try statement.bindText(6, occurrence_json);
        try statement.done();
    }
    for (request.document.activeWorkouts) |record| {
        const athlete = record.athleteId orelse "";
        const exists = try portableActiveExists(self, record.hostScopeKey, athlete, record.workoutId);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        if (exists) try deletePortableWorkout(self, record.hostScopeKey, athlete, record.workoutId);
        const snapshot = tracking_protocol.snapshotToDomain(record.snapshot, try portableSnapshotStorage(allocator, record.snapshot)) catch return error.InvalidData;
        if (snapshot.workouts.len != 1) return error.InvalidData;
        const workout = snapshot.workouts[0];
        if (!std.mem.eql(u8, workout.scope.host_scope_key.bytes, record.hostScopeKey) or
            !std.mem.eql(u8, athleteKey(workout.scope), athlete) or
            !std.mem.eql(u8, workout.id.bytes, record.workoutId) or (workout.status != .active and workout.status != .paused)) return error.InvalidData;
        try insertTrackedWorkout(self, allocator, workout);
        try persistWorkoutState(self, allocator, workout);
        for (snapshot.start_receipts) |receipt| try insertStartReceipt(self, receipt.command, receipt.accepted);
    }
    for (request.document.completedWorkouts) |record| {
        const exists = try portableRecordExists(self, "SELECT 1 FROM history WHERE host_scope_key = ?1 AND workout_id = ?2", record.hostScopeKey, record.workout.id);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        try self.appendCompletedRecord(allocator, record);
    }
    for (request.document.acceptedRecommendations) |record| {
        const exists = try portableRecordExists(self, "SELECT 1 FROM accepted_recommendations WHERE host_scope_key = ?1 AND accepted_recommendation_id = ?2", record.hostScopeKey, record.id);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        try appendAcceptedRecommendationCallback(self, .{ .id = record.id, .host_scope_key = record.hostScopeKey, .accepted_at = record.acceptedAt, .result = record.result });
    }
    for (request.document.acceptedProgramRecommendations) |record| {
        const exists = try portableRecordExists(self, "SELECT 1 FROM accepted_program_recommendations WHERE host_scope_key = ?1 AND accepted_recommendation_id = ?2", record.hostScopeKey, record.id);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        const result_json = try encodeAlloc(allocator, record.result);
        defer allocator.free(result_json);
        var statement = try self.prepare("INSERT INTO accepted_program_recommendations (host_scope_key, accepted_recommendation_id, accepted_at, result_json) VALUES (?1, ?2, ?3, ?4) ON CONFLICT (host_scope_key, accepted_recommendation_id) DO UPDATE SET accepted_at=excluded.accepted_at, result_json=excluded.result_json");
        defer statement.finalize();
        try statement.bindText(1, record.hostScopeKey);
        try statement.bindText(2, record.id);
        try statement.bindText(3, record.acceptedAt);
        try statement.bindText(4, result_json);
        try statement.done();
    }
    for (request.document.methodologyStates) |record| {
        const exists = try portableRecordExists(self, "SELECT 1 FROM methodology_state WHERE host_scope_key = ?1 AND methodology_id = ?2", record.hostScopeKey, record.methodologyId);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        const revision = std.fmt.parseInt(u64, record.revision, 10) catch return error.InvalidData;
        const state_json = try encodeAlloc(allocator, record.state);
        defer allocator.free(state_json);
        var statement = try self.prepare("INSERT INTO methodology_state (host_scope_key, methodology_id, methodology_version, state_schema_version, state_json, revision, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7) ON CONFLICT (host_scope_key, methodology_id) DO UPDATE SET methodology_version=excluded.methodology_version, state_schema_version=excluded.state_schema_version, state_json=excluded.state_json, revision=excluded.revision, updated_at=excluded.updated_at");
        defer statement.finalize();
        try statement.bindText(1, record.hostScopeKey);
        try statement.bindText(2, record.methodologyId);
        try statement.bindText(3, record.methodologyVersion);
        try statement.bindInt(4, record.state.schemaVersion);
        try statement.bindText(5, state_json);
        try statement.bindInt(6, revision);
        try statement.bindText(7, record.updatedAt);
        try statement.done();
    }
    for (request.document.progressionStates) |record| {
        const exists = try portableRecordExists(self, "SELECT 1 FROM progression_state WHERE host_scope_key = ?1 AND state_id = ?2", record.hostScopeKey, record.stateId);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        const state_json = try encodeAlloc(allocator, record.state);
        defer allocator.free(state_json);
        var statement = try self.prepare("INSERT INTO progression_state (host_scope_key, state_id, progression_id, progression_version, state_json, revision, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7) ON CONFLICT (host_scope_key, state_id) DO UPDATE SET progression_id=excluded.progression_id, progression_version=excluded.progression_version, state_json=excluded.state_json, revision=excluded.revision, updated_at=excluded.updated_at");
        defer statement.finalize();
        try statement.bindText(1, record.hostScopeKey);
        try statement.bindText(2, record.stateId);
        try statement.bindText(3, record.progressionId);
        try statement.bindText(4, record.progressionVersion);
        try statement.bindText(5, state_json);
        try statement.bindText(6, record.revision);
        try statement.bindText(7, record.updatedAt);
        try statement.done();
    }
    for (request.document.programStates) |record| {
        const exists = try portableRecordExists(self, "SELECT 1 FROM program_state WHERE host_scope_key = ?1 AND program_id = ?2", record.hostScopeKey, record.programId);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        const state_json = try encodeAlloc(allocator, record.state);
        defer allocator.free(state_json);
        var statement = try self.prepare("INSERT INTO program_state (host_scope_key, program_id, strategy_id, strategy_version, state_json, revision, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7) ON CONFLICT (host_scope_key, program_id) DO UPDATE SET strategy_id=excluded.strategy_id, strategy_version=excluded.strategy_version, state_json=excluded.state_json, revision=excluded.revision, updated_at=excluded.updated_at");
        defer statement.finalize();
        try statement.bindText(1, record.hostScopeKey);
        try statement.bindText(2, record.programId);
        try statement.bindText(3, record.strategyId);
        try statement.bindText(4, record.strategyVersion);
        try statement.bindText(5, state_json);
        try statement.bindText(6, record.revision);
        try statement.bindText(7, record.updatedAt);
        try statement.done();
    }
    for (request.document.workflowRecovery) |record| {
        const exists = try portableRecordExists(self, "SELECT 1 FROM workflow_recovery WHERE host_scope_key = ?1 AND workflow_id = ?2", record.hostScopeKey, record.workflowId);
        if (exists and request.mode == .merge and request.conflictPolicy == .keepExisting) continue;
        const payload = try encodeAlloc(allocator, record.payload);
        defer allocator.free(payload);
        try putRecoveryCallback(self, .{
            .key = .{ .host_scope_key = record.hostScopeKey, .workflow_id = record.workflowId },
            .kind = record.kind,
            .status = if (record.status == .pending) .pending else .completed,
            .idempotency_key = record.idempotencyKey,
            .payload_json = payload,
            .updated_at = record.updatedAt,
        });
    }
    try self.execute("COMMIT");
    return plan;
}

fn portableSnapshotStorage(allocator: std.mem.Allocator, snapshot: tracking_protocol.TrackingSnapshot) TrackingError!tracking_protocol.SnapshotConversionStorage {
    var exercise_count: usize = 0;
    var set_count: usize = 0;
    var metric_count: usize = 0;
    var segment_count: usize = 0;
    var prescribed_exercise_count: usize = 0;
    var prescribed_set_count: usize = 0;
    var tag_count: usize = 0;
    for (snapshot.workouts) |workout| {
        exercise_count += workout.exercises.len;
        prescribed_exercise_count += workout.prescription.len;
        for (workout.exercises) |exercise| {
            set_count += exercise.sets.len;
            for (exercise.sets) |set| {
                metric_count = checkedMetricCount(metric_count, set.targetMetrics.len, set.actualMetrics.len) catch return error.InvalidData;
                if (set.effort) |effort| {
                    segment_count = std.math.add(usize, segment_count, effort.segments.len) catch return error.InvalidData;
                    for (effort.segments) |segment|
                        metric_count = std.math.add(usize, metric_count, segment.actualMetrics.len) catch return error.InvalidData;
                }
            }
        }
        for (workout.prescription) |exercise| {
            prescribed_set_count += exercise.sets.len;
            tag_count += exercise.tags.len;
            for (exercise.sets) |set| metric_count += set.targetMetrics.len;
        }
    }
    return .{
        .workouts = try allocator.alloc(tracking.Workout, snapshot.workouts.len),
        .receipts = try allocator.alloc(tracking.StartReceipt, snapshot.startReceipts.len),
        .exercises = try allocator.alloc(tracking.ExerciseMembership, exercise_count),
        .sets = try allocator.alloc(tracking.TrackedSet, set_count),
        .segments = try allocator.alloc(tracking.Segment, segment_count),
        .metrics = try allocator.alloc(tracking.Metric, metric_count),
        .prescription_exercises = try allocator.alloc(tracking.PrescribedExercise, prescribed_exercise_count),
        .prescription_sets = try allocator.alloc(tracking.PrescribedSet, prescribed_set_count),
        .tags = try allocator.alloc(tracking.Id, tag_count),
        .catalog = try allocator.alloc(tracking.ExerciseCatalogEntry, snapshot.exerciseCatalog.len),
    };
}

fn portableRecordExists(self: *Adapter, sql: []const u8, scope: []const u8, id: []const u8) persistence.AdapterError!bool {
    var statement = try self.prepare(sql);
    defer statement.finalize();
    try statement.bindText(1, scope);
    try statement.bindText(2, id);
    return statement.row();
}

fn portableRecordExists3(self: *Adapter, sql: []const u8, scope: []const u8, first_id: []const u8, second_id: []const u8) persistence.AdapterError!bool {
    var statement = try self.prepare(sql);
    defer statement.finalize();
    try statement.bindText(1, scope);
    try statement.bindText(2, first_id);
    try statement.bindText(3, second_id);
    return statement.row();
}

fn portableProgramDefinitionMatches(self: *Adapter, scope: []const u8, reference: persistence.canonical.ProgramDefinitionReference) persistence.AdapterError!bool {
    var statement = try self.prepare(
        \\SELECT configuration_fingerprint FROM program_definitions
        \\WHERE host_scope_key=?1 AND definition_id=?2 AND definition_version=?3
    );
    defer statement.finalize();
    try statement.bindText(1, scope);
    try statement.bindText(2, reference.id);
    try statement.bindText(3, reference.version);
    if (!try statement.row()) return false;
    return std.mem.eql(u8, column(statement.raw, 0) orelse return error.InvalidData, reference.configurationFingerprint);
}

fn portableProgramInstanceMatches(self: *Adapter, scope: []const u8, instance_id: []const u8, reference: persistence.canonical.ProgramDefinitionReference) persistence.AdapterError!bool {
    var statement = try self.prepare(
        \\SELECT definition_id, definition_version, configuration_fingerprint
        \\FROM program_instances WHERE host_scope_key=?1 AND instance_id=?2
    );
    defer statement.finalize();
    try statement.bindText(1, scope);
    try statement.bindText(2, instance_id);
    if (!try statement.row()) return false;
    const persisted: persistence.canonical.ProgramDefinitionReference = .{
        .id = column(statement.raw, 0) orelse return error.InvalidData,
        .version = column(statement.raw, 1) orelse return error.InvalidData,
        .configurationFingerprint = column(statement.raw, 2) orelse return error.InvalidData,
    };
    return programDefinitionReferencesEqual(persisted, reference);
}

fn portableActiveExists(self: *Adapter, scope: []const u8, athlete: []const u8, id: []const u8) persistence.AdapterError!bool {
    var statement = try self.prepare("SELECT 1 FROM tracking_workouts WHERE host_scope_key=?1 AND athlete_id=?2 AND workout_id=?3");
    defer statement.finalize();
    try statement.bindText(1, scope);
    try statement.bindText(2, athlete);
    try statement.bindText(3, id);
    return statement.row();
}

fn appendPortableConflicts(self: *Adapter, document: portable.Document, issues: []portable.Issue) persistence.AdapterError!usize {
    var count: usize = 0;
    for (document.catalogReferences) |record| if (try portableRecordExists(self, "SELECT 1 FROM portable_catalog_references WHERE host_scope_key=?1 AND exercise_id=?2", record.hostScopeKey, record.exerciseId)) appendPortableConflict(issues, &count, "/document/catalogReferences");
    for (document.customExercises) |record| if (try portableRecordExists(self, "SELECT 1 FROM catalog WHERE host_scope_key=?1 AND exercise_id=?2", record.hostScopeKey, record.exercise.id)) appendPortableConflict(issues, &count, "/document/customExercises");
    for (document.templates) |record| if (try portableRecordExists(self, "SELECT 1 FROM workout_templates WHERE host_scope_key=?1 AND template_id=?2", record.hostScopeKey, record.template.id)) appendPortableConflict(issues, &count, "/document/templates");
    for (document.athleteProfiles) |record| if (try portableRecordExists(self, "SELECT 1 FROM athlete_profiles WHERE host_scope_key=?1 AND athlete_profile_id=?2", record.hostScopeKey, record.profile.id)) appendPortableConflict(issues, &count, "/document/athleteProfiles");
    for (document.programDefinitions) |record| if (try portableRecordExists3(self, "SELECT 1 FROM program_definitions WHERE host_scope_key=?1 AND definition_id=?2 AND definition_version=?3", record.hostScopeKey, record.definition.id, record.definition.version)) appendPortableConflict(issues, &count, "/document/programDefinitions");
    for (document.programInstances) |record| if (try portableRecordExists(self, "SELECT 1 FROM program_instances WHERE host_scope_key=?1 AND instance_id=?2", record.hostScopeKey, record.instance.id)) appendPortableConflict(issues, &count, "/document/programInstances");
    for (document.programOccurrences) |record| if (try portableRecordExists3(self, "SELECT 1 FROM program_occurrences WHERE host_scope_key=?1 AND instance_id=?2 AND occurrence_id=?3", record.hostScopeKey, record.occurrence.instanceId, record.occurrence.occurrenceId)) appendPortableConflict(issues, &count, "/document/programOccurrences");
    for (document.activeWorkouts) |record| if (try portableActiveExists(self, record.hostScopeKey, record.athleteId orelse "", record.workoutId)) appendPortableConflict(issues, &count, "/document/activeWorkouts");
    for (document.completedWorkouts) |record| if (try portableRecordExists(self, "SELECT 1 FROM history WHERE host_scope_key=?1 AND workout_id=?2", record.hostScopeKey, record.workout.id)) appendPortableConflict(issues, &count, "/document/completedWorkouts");
    for (document.acceptedRecommendations) |record| if (try portableRecordExists(self, "SELECT 1 FROM accepted_recommendations WHERE host_scope_key=?1 AND accepted_recommendation_id=?2", record.hostScopeKey, record.id)) appendPortableConflict(issues, &count, "/document/acceptedRecommendations");
    for (document.acceptedProgramRecommendations) |record| if (try portableRecordExists(self, "SELECT 1 FROM accepted_program_recommendations WHERE host_scope_key=?1 AND accepted_recommendation_id=?2", record.hostScopeKey, record.id)) appendPortableConflict(issues, &count, "/document/acceptedProgramRecommendations");
    for (document.methodologyStates) |record| if (try portableRecordExists(self, "SELECT 1 FROM methodology_state WHERE host_scope_key=?1 AND methodology_id=?2", record.hostScopeKey, record.methodologyId)) appendPortableConflict(issues, &count, "/document/methodologyStates");
    for (document.progressionStates) |record| if (try portableRecordExists(self, "SELECT 1 FROM progression_state WHERE host_scope_key=?1 AND state_id=?2", record.hostScopeKey, record.stateId)) appendPortableConflict(issues, &count, "/document/progressionStates");
    for (document.programStates) |record| if (try portableRecordExists(self, "SELECT 1 FROM program_state WHERE host_scope_key=?1 AND program_id=?2", record.hostScopeKey, record.programId)) appendPortableConflict(issues, &count, "/document/programStates");
    for (document.workflowRecovery) |record| if (try portableRecordExists(self, "SELECT 1 FROM workflow_recovery WHERE host_scope_key=?1 AND workflow_id=?2", record.hostScopeKey, record.workflowId)) appendPortableConflict(issues, &count, "/document/workflowRecovery");
    return count;
}

fn appendPortableConflict(issues: []portable.Issue, count: *usize, path: []const u8) void {
    if (count.* >= issues.len or count.* >= portable.max_issues) return;
    issues[count.*] = .{ .code = "portable.conflict", .path = path, .message = "A persisted record already exists for this portable record.", .severity = .@"error" };
    count.* += 1;
}

fn upsertPortableExercise(self: *Adapter, allocator: std.mem.Allocator, record: portable.CustomExerciseRecord, updated_at: []const u8) persistence.CapabilityError!void {
    const payload = try encodeAlloc(allocator, record.exercise);
    defer allocator.free(payload);
    var statement = try self.prepare("INSERT INTO catalog (host_scope_key, exercise_id, payload, archived, revision, updated_at) VALUES (?1, ?2, ?3, 0, 1, ?4) ON CONFLICT (host_scope_key, exercise_id) DO UPDATE SET payload=excluded.payload, archived=0, revision=catalog.revision+1, updated_at=excluded.updated_at");
    defer statement.finalize();
    try statement.bindText(1, record.hostScopeKey);
    try statement.bindText(2, record.exercise.id);
    try statement.bindText(3, payload);
    try statement.bindText(4, updated_at);
    try statement.done();
    var clear = try self.prepare("DELETE FROM catalog_search_terms WHERE host_scope_key=?1 AND exercise_id=?2");
    defer clear.finalize();
    try clear.bindText(1, record.hostScopeKey);
    try clear.bindText(2, record.exercise.id);
    try clear.done();
    var search = try self.prepare("INSERT OR IGNORE INTO catalog_search_terms (host_scope_key, exercise_id, term) VALUES (?1, ?2, lower(?3))");
    defer search.finalize();
    try insertSearchTerm(search, record.hostScopeKey, record.exercise.id, record.exercise.id);
    if (record.exercise.name) |name| try insertSearchTerm(search, record.hostScopeKey, record.exercise.id, name);
    for (record.exercise.aliases) |alias| try insertSearchTerm(search, record.hostScopeKey, record.exercise.id, alias);
}

fn deletePortableScopes(self: *Adapter, allocator: std.mem.Allocator, document: portable.Document) persistence.CapabilityError!void {
    var scopes: std.ArrayList([]const u8) = .empty;
    defer scopes.deinit(allocator);
    for (document.catalogReferences) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.customExercises) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.templates) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.athleteProfiles) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.programDefinitions) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.programInstances) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.programOccurrences) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.activeWorkouts) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.completedWorkouts) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.acceptedRecommendations) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.acceptedProgramRecommendations) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.methodologyStates) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.progressionStates) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.programStates) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    for (document.workflowRecovery) |record| try appendUniqueScope(allocator, &scopes, record.hostScopeKey);
    const statements = [_][]const u8{
        "DELETE FROM tracking_set_command_receipts WHERE host_scope_key=?1",
        "DELETE FROM tracking_exercise_command_receipts WHERE host_scope_key=?1",
        "DELETE FROM tracking_workout_end_receipts WHERE host_scope_key=?1",
        "DELETE FROM tracking_correction_receipts WHERE host_scope_key=?1",
        "DELETE FROM tracking_command_receipts WHERE host_scope_key=?1",
        "DELETE FROM tracking_workout_sets WHERE host_scope_key=?1",
        "DELETE FROM tracking_workout_exercises WHERE host_scope_key=?1",
        "DELETE FROM tracking_workouts WHERE host_scope_key=?1",
        "DELETE FROM catalog_search_terms WHERE host_scope_key=?1",
        "DELETE FROM catalog_command_receipts WHERE host_scope_key=?1",
        "DELETE FROM catalog WHERE host_scope_key=?1",
        "DELETE FROM history WHERE host_scope_key=?1",
        "DELETE FROM methodology_state WHERE host_scope_key=?1",
        "DELETE FROM portable_catalog_references WHERE host_scope_key=?1",
        "DELETE FROM accepted_recommendations WHERE host_scope_key=?1",
        "DELETE FROM accepted_program_recommendations WHERE host_scope_key=?1",
        "DELETE FROM program_occurrences WHERE host_scope_key=?1",
        "DELETE FROM program_instances WHERE host_scope_key=?1",
        "DELETE FROM program_definitions WHERE host_scope_key=?1",
        "DELETE FROM progression_state WHERE host_scope_key=?1",
        "DELETE FROM program_state WHERE host_scope_key=?1",
        "DELETE FROM workout_templates WHERE host_scope_key=?1",
        "DELETE FROM athlete_profiles WHERE host_scope_key=?1",
        "DELETE FROM workflow_recovery WHERE host_scope_key=?1",
    };
    for (scopes.items) |scope| for (statements) |sql| try executeScopeDelete(self, sql, scope);
}

fn appendUniqueScope(allocator: std.mem.Allocator, scopes: *std.ArrayList([]const u8), scope: []const u8) std.mem.Allocator.Error!void {
    for (scopes.items) |existing| if (std.mem.eql(u8, existing, scope)) return;
    try scopes.append(allocator, scope);
}

fn executeScopeDelete(self: *Adapter, sql: []const u8, scope: []const u8) persistence.AdapterError!void {
    var statement = try self.prepare(sql);
    defer statement.finalize();
    try statement.bindText(1, scope);
    try statement.done();
}

fn deletePortableWorkout(self: *Adapter, scope: []const u8, athlete: []const u8, workout_id: []const u8) persistence.AdapterError!void {
    const statements = [_][]const u8{
        "DELETE FROM tracking_set_command_receipts WHERE host_scope_key=?1 AND athlete_id=?2 AND workout_id=?3",
        "DELETE FROM tracking_exercise_command_receipts WHERE host_scope_key=?1 AND athlete_id=?2 AND workout_id=?3",
        "DELETE FROM tracking_workout_end_receipts WHERE host_scope_key=?1 AND athlete_id=?2 AND workout_id=?3",
        "DELETE FROM tracking_correction_receipts WHERE host_scope_key=?1 AND athlete_id=?2 AND workout_id=?3",
        "DELETE FROM tracking_command_receipts WHERE host_scope_key=?1 AND athlete_id=?2 AND workout_id=?3",
        "DELETE FROM tracking_workout_sets WHERE host_scope_key=?1 AND athlete_id=?2 AND workout_id=?3",
        "DELETE FROM tracking_workout_exercises WHERE host_scope_key=?1 AND athlete_id=?2 AND workout_id=?3",
        "DELETE FROM tracking_workouts WHERE host_scope_key=?1 AND athlete_id=?2 AND workout_id=?3",
    };
    for (statements) |sql| {
        var statement = try self.prepare(sql);
        defer statement.finalize();
        try statement.bindText(1, scope);
        try statement.bindText(2, athlete);
        try statement.bindText(3, workout_id);
        try statement.done();
    }
}

fn loadCatalogCallback(
    context: *anyopaque,
    allocator: std.mem.Allocator,
    scope: persistence.CatalogScope,
) persistence.CapabilityError![]const persistence.canonical.Exercise {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var statement = try self.prepare(
        \\SELECT payload FROM catalog
        \\WHERE host_scope_key = ?1 AND archived = 0
        \\ORDER BY exercise_id
    );
    defer statement.finalize();
    try statement.bindText(1, scope.host_scope_key);
    var values: std.ArrayList(persistence.canonical.Exercise) = .empty;
    errdefer values.deinit(allocator);
    while (try statement.row()) {
        try values.append(
            allocator,
            try parseColumn(
                persistence.canonical.Exercise,
                allocator,
                statement.raw,
                0,
            ),
        );
    }
    return values.toOwnedSlice(allocator);
}

fn loadHistoryCallback(
    context: *anyopaque,
    allocator: std.mem.Allocator,
    query: persistence.HistoryQuery,
) persistence.CapabilityError!persistence.canonical.HistorySnapshot {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var statement = try self.prepare(
        \\SELECT payload FROM history
        \\WHERE host_scope_key = ?1 AND completed_at <= ?2
        \\ORDER BY completed_at, workout_id
    );
    defer statement.finalize();
    try statement.bindText(1, query.host_scope_key);
    try statement.bindText(2, query.through);
    var values: std.ArrayList(persistence.canonical.CompletedWorkout) = .empty;
    errdefer values.deinit(allocator);
    while (try statement.row()) {
        const workout = try parseColumn(
            persistence.canonical.CompletedWorkout,
            allocator,
            statement.raw,
            0,
        );
        if (query.exercise_ids.len == 0 or
            workoutContainsAny(workout, query.exercise_ids))
        {
            try values.append(allocator, workout);
        }
    }
    return .{ .workouts = try values.toOwnedSlice(allocator) };
}

fn loadStateCallback(
    context: *anyopaque,
    allocator: std.mem.Allocator,
    key: persistence.MethodologyStateKey,
) persistence.CapabilityError!?persistence.MethodologyStateRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var statement = try self.prepare(
        \\SELECT methodology_version, state_schema_version, state_json,
        \\       revision, updated_at
        \\FROM methodology_state
        \\WHERE host_scope_key = ?1 AND methodology_id = ?2
    );
    defer statement.finalize();
    try statement.bindText(1, key.host_scope_key);
    try statement.bindText(2, key.methodology_id);
    if (!try statement.row()) return null;
    return try readStateRecord(allocator, statement.raw, key);
}

fn loadAthleteProfileCallback(
    context: *anyopaque,
    allocator: std.mem.Allocator,
    key: persistence.AthleteProfileKey,
) persistence.CapabilityError!?persistence.AthleteProfileRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    var statement = try self.prepare(
        \\SELECT profile_json, revision, fingerprint
        \\FROM athlete_profiles
        \\WHERE host_scope_key = ?1 AND athlete_profile_id = ?2
    );
    defer statement.finalize();
    try statement.bindText(1, key.host_scope_key);
    try statement.bindText(2, key.athlete_profile_id);
    if (!try statement.row()) return null;
    return try readAthleteProfileRecord(allocator, statement.raw, key);
}

fn compareAndSetAthleteProfileCallback(
    context: *anyopaque,
    allocator: std.mem.Allocator,
    change: persistence.CompareAndSetAthleteProfile,
) persistence.StateStoreError!persistence.AthleteProfileRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    if (change.key.host_scope_key.len == 0 or change.key.athlete_profile_id.len == 0 or
        !std.mem.eql(u8, change.next_profile.id, change.key.athlete_profile_id))
        return error.InvalidData;

    return storeTransaction(persistence.AthleteProfileRecord, self, allocator, change, compareAndSetAthleteProfile);
}

fn compareAndSetAthleteProfile(
    self: *Adapter,
    allocator: std.mem.Allocator,
    change: persistence.CompareAndSetAthleteProfile,
) persistence.StateStoreError!persistence.AthleteProfileRecord {
    const current = try loadAthleteProfileCallback(self, allocator, change.key);
    const actual_revision = if (current) |record| record.profile.revision else null;
    if (actual_revision != change.expected_revision) {
        return error.Conflict;
    }
    const next_revision = nextAthleteProfileRevision(actual_revision) catch return error.InvalidData;
    var profile = change.next_profile;
    profile.revision = next_revision;
    const profile_json = try encodeAlloc(allocator, profile);
    defer allocator.free(profile_json);
    const fingerprint = athleteProfileFingerprint(profile_json);

    var statement = try self.prepare(
        \\INSERT INTO athlete_profiles
        \\  (host_scope_key, athlete_profile_id, profile_json, revision, fingerprint, updated_at)
        \\VALUES (?1, ?2, ?3, ?4, ?5, CURRENT_TIMESTAMP)
        \\ON CONFLICT (host_scope_key, athlete_profile_id) DO UPDATE SET
        \\  profile_json = excluded.profile_json,
        \\  revision = excluded.revision,
        \\  fingerprint = excluded.fingerprint,
        \\  updated_at = excluded.updated_at
    );
    defer statement.finalize();
    try statement.bindText(1, change.key.host_scope_key);
    try statement.bindText(2, change.key.athlete_profile_id);
    try statement.bindText(3, profile_json);
    try statement.bindInt(4, next_revision);
    try statement.bindText(5, &fingerprint);
    try statement.done();

    return (try loadAthleteProfileCallback(self, allocator, change.key)) orelse
        return error.OperationFailed;
}

fn compareAndSetStateCallback(
    context: *anyopaque,
    allocator: std.mem.Allocator,
    change: persistence.CompareAndSetMethodologyState,
) persistence.StateStoreError!persistence.MethodologyStateRecord {
    const self: *Adapter = @ptrCast(@alignCast(context));
    return storeTransaction(persistence.MethodologyStateRecord, self, allocator, change, compareAndSetState);
}

fn compareAndSetState(
    self: *Adapter,
    allocator: std.mem.Allocator,
    change: persistence.CompareAndSetMethodologyState,
) persistence.StateStoreError!persistence.MethodologyStateRecord {
    const current = try loadStateCallback(self, allocator, change.key);
    const actual_revision = if (current) |record| record.revision else null;
    if (!optionalStringsEqual(actual_revision, change.expected_revision)) {
        return error.Conflict;
    }
    const next_revision = nextMethodologyStateRevision(actual_revision) catch
        return error.InvalidData;
    const state_json = try encodeAlloc(allocator, change.next_state);
    defer allocator.free(state_json);
    var statement = try self.prepare(
        \\INSERT INTO methodology_state
        \\  (host_scope_key, methodology_id, methodology_version,
        \\   state_schema_version, state_json, revision, updated_at)
        \\VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
        \\ON CONFLICT (host_scope_key, methodology_id) DO UPDATE SET
        \\  methodology_version = excluded.methodology_version,
        \\  state_schema_version = excluded.state_schema_version,
        \\  state_json = excluded.state_json,
        \\  revision = excluded.revision,
        \\  updated_at = excluded.updated_at
    );
    defer statement.finalize();
    try statement.bindText(1, change.key.host_scope_key);
    try statement.bindText(2, change.key.methodology_id);
    try statement.bindText(3, change.methodology_version);
    try statement.bindInt(4, change.next_state.schemaVersion);
    try statement.bindText(5, state_json);
    try statement.bindInt(6, next_revision);
    try statement.bindText(7, change.updated_at);
    try statement.done();

    const revision = try std.fmt.allocPrint(allocator, "{d}", .{next_revision});
    return .{
        .key = .{
            .host_scope_key = try allocator.dupe(u8, change.key.host_scope_key),
            .methodology_id = try allocator.dupe(u8, change.key.methodology_id),
        },
        .methodology_version = try allocator.dupe(u8, change.methodology_version),
        .state = change.next_state,
        .revision = revision,
        .updated_at = try allocator.dupe(u8, change.updated_at),
    };
}

fn checkedMetricCount(
    current_count: usize,
    target_count: usize,
    actual_count: usize,
) error{Overflow}!usize {
    const set_metric_count = std.math.add(usize, target_count, actual_count) catch
        return error.Overflow;
    return std.math.add(usize, current_count, set_metric_count) catch
        return error.Overflow;
}

fn nextMethodologyStateRevision(
    current_revision: ?[]const u8,
) error{ InvalidRevision, RevisionOverflow }!u64 {
    const revision_text = current_revision orelse return 1;
    const revision = std.fmt.parseInt(u64, revision_text, 10) catch
        return error.InvalidRevision;
    return std.math.add(u64, revision, 1) catch return error.RevisionOverflow;
}

fn nextAthleteProfileRevision(current_revision: ?u64) error{RevisionOverflow}!u64 {
    const current = current_revision orelse return 1;
    const next = std.math.add(u64, current, 1) catch return error.RevisionOverflow;
    if (next > std.math.maxInt(i64)) return error.RevisionOverflow;
    return next;
}

test "methodology state revisions and metric counts reject overflow" {
    try std.testing.expectEqual(
        @as(u64, 1),
        try nextMethodologyStateRevision(null),
    );
    try std.testing.expectEqual(
        @as(u64, 2),
        try nextMethodologyStateRevision("1"),
    );
    try std.testing.expectError(
        error.InvalidRevision,
        nextMethodologyStateRevision("invalid"),
    );
    try std.testing.expectError(
        error.RevisionOverflow,
        nextMethodologyStateRevision("18446744073709551615"),
    );
    try std.testing.expectError(
        error.Overflow,
        checkedMetricCount(0, std.math.maxInt(usize), 1),
    );
    try std.testing.expectError(
        error.Overflow,
        checkedMetricCount(std.math.maxInt(usize), 1, 0),
    );
}

fn readStateRecord(
    allocator: std.mem.Allocator,
    statement: *c.sqlite3_stmt,
    key: persistence.MethodologyStateKey,
) persistence.CapabilityError!persistence.MethodologyStateRecord {
    const methodology_version = try dupeColumn(allocator, statement, 0);
    const schema = std.math.cast(u32, c.sqlite3_column_int64(statement, 1)) orelse return error.InvalidData;
    const json = column(statement, 2) orelse return error.InvalidData;
    const state = std.json.parseFromSliceLeaky(
        persistence.canonical.MethodologyState,
        allocator,
        json,
        .{ .allocate = .alloc_always },
    ) catch return error.InvalidData;
    if (state.schemaVersion != schema) return error.InvalidData;
    const revision = try std.fmt.allocPrint(
        allocator,
        "{d}",
        .{c.sqlite3_column_int64(statement, 3)},
    );
    return .{
        .key = .{
            .host_scope_key = try allocator.dupe(u8, key.host_scope_key),
            .methodology_id = try allocator.dupe(u8, key.methodology_id),
        },
        .methodology_version = methodology_version,
        .state = state,
        .revision = revision,
        .updated_at = try dupeColumn(allocator, statement, 4),
    };
}

fn readAthleteProfileRecord(
    allocator: std.mem.Allocator,
    statement: *c.sqlite3_stmt,
    key: persistence.AthleteProfileKey,
) persistence.CapabilityError!persistence.AthleteProfileRecord {
    const json = column(statement, 0) orelse return error.InvalidData;
    const stored_revision = c.sqlite3_column_int64(statement, 1);
    if (stored_revision <= 0) return error.InvalidData;
    const fingerprint = column(statement, 2) orelse return error.InvalidData;
    const expected_fingerprint = athleteProfileFingerprint(json);
    if (!std.mem.eql(u8, fingerprint, &expected_fingerprint)) return error.InvalidData;
    const profile = std.json.parseFromSliceLeaky(
        persistence.canonical.AthleteProfile,
        allocator,
        json,
        .{ .allocate = .alloc_always },
    ) catch return error.InvalidData;
    if (!std.mem.eql(u8, profile.id, key.athlete_profile_id) or
        profile.revision != @as(u64, @intCast(stored_revision))) return error.InvalidData;
    return .{
        .key = .{
            .host_scope_key = try allocator.dupe(u8, key.host_scope_key),
            .athlete_profile_id = try allocator.dupe(u8, key.athlete_profile_id),
        },
        .profile = profile,
    };
}

fn athleteProfileFingerprint(profile_json: []const u8) [64]u8 {
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    hasher.update("caudex:sqlite-athlete-profile:v1\x00");
    hasher.update(profile_json);
    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.fmt.bytesToHex(digest, .lower);
}

fn parseColumn(
    comptime T: type,
    allocator: std.mem.Allocator,
    statement: *c.sqlite3_stmt,
    index: c_int,
) persistence.CapabilityError!T {
    const json = column(statement, index) orelse return error.InvalidData;
    return std.json.parseFromSliceLeaky(
        T,
        allocator,
        json,
        .{ .allocate = .alloc_always },
    ) catch return error.InvalidData;
}

/// Exercises the same persisted JSON decoder used by adapter row readers.
/// This is intentionally narrow: fuzzing SQLite's SQL engine is out of scope.
pub fn fuzzDecodePersistedExercise(
    allocator: std.mem.Allocator,
    payload: []const u8,
) persistence.CapabilityError!void {
    if (payload.len > 1024 * 1024) return error.InvalidData;
    _ = std.json.parseFromSliceLeaky(
        persistence.canonical.Exercise,
        allocator,
        payload,
        .{ .allocate = .alloc_always },
    ) catch return error.InvalidData;
}

fn encodeAlloc(
    allocator: std.mem.Allocator,
    value: anytype,
) persistence.CapabilityError![]u8 {
    const buffer = try allocator.alloc(u8, 1024 * 1024);
    errdefer allocator.free(buffer);
    const encoded = caudex.canonical_json.encode(value, buffer) catch
        return error.InvalidData;
    return allocator.realloc(buffer, encoded.len);
}

fn column(statement: *c.sqlite3_stmt, index: c_int) ?[]const u8 {
    const bytes = c.sqlite3_column_text(statement, index) orelse return null;
    const length: usize = @intCast(c.sqlite3_column_bytes(statement, index));
    return bytes[0..length];
}

fn dupeColumn(
    allocator: std.mem.Allocator,
    statement: *c.sqlite3_stmt,
    index: c_int,
) persistence.CapabilityError![]const u8 {
    return allocator.dupe(u8, column(statement, index) orelse
        return error.InvalidData);
}

fn workoutContainsAny(
    workout: persistence.canonical.CompletedWorkout,
    exercise_ids: []const []const u8,
) bool {
    for (workout.exercises) |exercise| {
        for (exercise_ids) |id| {
            if (std.mem.eql(u8, exercise.exerciseId, id)) return true;
        }
    }
    return false;
}

fn optionalStringsEqual(left: ?[]const u8, right: ?[]const u8) bool {
    if (left == null or right == null) return left == null and right == null;
    return std.mem.eql(u8, left.?, right.?);
}

fn mapStatus(status: c_int) persistence.AdapterError {
    return switch (status) {
        c.SQLITE_BUSY, c.SQLITE_LOCKED => error.Unavailable,
        c.SQLITE_NOMEM => error.OperationFailed,
        c.SQLITE_SCHEMA => error.UnsupportedVersion,
        c.SQLITE_CORRUPT, c.SQLITE_NOTADB => error.InvalidData,
        else => error.OperationFailed,
    };
}

fn mapOpenStatus(status: c_int) OpenError {
    return switch (status) {
        c.SQLITE_BUSY, c.SQLITE_LOCKED => error.Busy,
        c.SQLITE_CORRUPT, c.SQLITE_NOTADB => error.Corrupt,
        else => error.OpenFailed,
    };
}

fn mapMigrationError(err: persistence.AdapterError) OpenError {
    return switch (err) {
        error.Unavailable => error.Busy,
        error.InvalidData => error.Corrupt,
        error.UnsupportedVersion => error.UnsupportedSchema,
        error.OperationFailed => error.MigrationFailed,
    };
}

fn mapMetadataError(err: persistence.AdapterError) MetadataError {
    return switch (err) {
        error.Unavailable => error.Busy,
        error.InvalidData, error.UnsupportedVersion => error.Corrupt,
        error.OperationFailed => error.OperationFailed,
    };
}

fn mapIntegrityError(err: persistence.AdapterError) IntegrityError {
    return switch (err) {
        error.Unavailable => error.Busy,
        error.InvalidData => error.Corrupt,
        error.UnsupportedVersion, error.OperationFailed => error.OperationFailed,
    };
}

fn requireNewRegularPath(io: std.Io, path: []const u8) TransferError!void {
    const stat = std.Io.Dir.cwd().statFile(io, path, .{ .follow_symlinks = false }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return error.OperationFailed,
    };
    if (stat.kind == .sym_link) return error.Symlink;
    return error.DestinationExists;
}

fn requireExistingRegularPath(io: std.Io, path: []const u8) TransferError!void {
    const stat = std.Io.Dir.cwd().statFile(io, path, .{ .follow_symlinks = false }) catch return error.OperationFailed;
    if (stat.kind == .sym_link) return error.Symlink;
    if (stat.kind != .file) return error.Incompatible;
}

fn copyToPath(source: *Adapter, io: std.Io, destination: [:0]const u8) TransferError!void {
    var target_raw: ?*c.sqlite3 = null;
    const status = c.sqlite3_open_v2(destination.ptr, &target_raw, c.SQLITE_OPEN_READWRITE | c.SQLITE_OPEN_CREATE | c.SQLITE_OPEN_FULLMUTEX, null);
    const target = target_raw orelse return mapTransferStatus(status);
    defer _ = c.sqlite3_close(target);
    if (status != c.SQLITE_OK) return mapTransferStatus(status);
    if (builtin.os.tag != .windows) {
        std.Io.Dir.cwd().setFilePermissions(io, destination, std.Io.File.Permissions.fromMode(0o600), .{ .follow_symlinks = false }) catch return error.OperationFailed;
    }
    try copyRaw(target, raw(source));
}

fn copyDatabase(destination: *Adapter, source: *Adapter) TransferError!void {
    try copyRaw(raw(destination), raw(source));
}

fn copyRaw(destination: *c.sqlite3, source: *c.sqlite3) TransferError!void {
    const backup = c.sqlite3_backup_init(destination, "main", source, "main") orelse return error.OperationFailed;
    defer _ = c.sqlite3_backup_finish(backup);
    const status = c.sqlite3_backup_step(backup, -1);
    if (status != c.SQLITE_DONE) return mapTransferStatus(status);
}

fn mapTransferStatus(status: c_int) TransferError {
    return switch (status) {
        c.SQLITE_BUSY, c.SQLITE_LOCKED => error.Busy,
        c.SQLITE_CORRUPT, c.SQLITE_NOTADB => error.Corrupt,
        else => error.OperationFailed,
    };
}

fn mapTransferOpenError(err: OpenError) TransferError {
    return switch (err) {
        error.Busy => error.Busy,
        error.Corrupt => error.Corrupt,
        error.UnsupportedSchema, error.MigrationFailed => error.Incompatible,
        error.OpenFailed => error.OperationFailed,
    };
}

fn mapTransferIntegrityError(err: IntegrityError) TransferError {
    return switch (err) {
        error.Busy => error.Busy,
        error.Corrupt => error.Corrupt,
        error.OperationFailed => error.OperationFailed,
    };
}
