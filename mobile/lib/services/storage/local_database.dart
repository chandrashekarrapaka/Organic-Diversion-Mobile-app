import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// SQLite database manager for offline route storage, drafts, issues, and outbox.
class LocalDatabase {
  LocalDatabase({
    DatabaseFactory? factory,
    String? dbPath,
  })  : _factory = factory,
        _customPath = dbPath;

  final DatabaseFactory? _factory;
  final String? _customPath;
  Database? _db;
  Future<Database>? _openFuture;

  Future<Database> get database async {
    if (_db != null && _db!.isOpen) return _db!;
    _openFuture ??= _open();
    return _openFuture!;
  }

  Future<Database> _open() async {
    final dbFactory = _factory ?? databaseFactory;
    final resolvedPath = _customPath ?? p.join(await dbFactory.getDatabasesPath(), 'od_fleet_offline.db');
    _db = await dbFactory.openDatabase(
      resolvedPath,
      options: OpenDatabaseOptions(
        version: 3,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
    _openFuture = null;
    return _db!;
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _createV2Tables(db);
    }
    if (oldVersion < 3) {
      await _upgradeToV3(db);
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE driver_profiles (
        driver_id TEXT PRIMARY KEY,
        employee_no TEXT NOT NULL,
        display_name TEXT NOT NULL,
        email TEXT NOT NULL,
        vehicle_no TEXT,
        route_no TEXT,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE route_days (
        route_day_id TEXT PRIMARY KEY,
        driver_id TEXT NOT NULL,
        route_no TEXT NOT NULL,
        route_name TEXT NOT NULL,
        service_date TEXT NOT NULL,
        vehicle_no TEXT NOT NULL,
        helper_name TEXT NOT NULL,
        route_version INTEGER NOT NULL,
        downloaded_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE route_stops (
        stop_id TEXT PRIMARY KEY,
        route_day_id TEXT NOT NULL,
        sequence_no INTEGER NOT NULL,
        customer_name TEXT NOT NULL,
        site_name TEXT NOT NULL,
        address TEXT NOT NULL,
        material TEXT NOT NULL,
        container_summary TEXT NOT NULL,
        planned_quantity INTEGER NOT NULL,
        status TEXT NOT NULL,
        service_type TEXT,
        site_latitude REAL,
        site_longitude REAL,
        driver_instructions TEXT,
        gate_instructions TEXT,
        actual_quantity INTEGER,
        not_present_quantity INTEGER,
        left_behind_quantity INTEGER,
        actual_weight_lb REAL,
        driver_notes TEXT,
        defer_reason TEXT,
        arrived_at TEXT,
        completed_at TEXT,
        arrival_latitude REAL,
        arrival_longitude REAL,
        arrival_accuracy REAL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE stop_execution_drafts (
        stop_id TEXT PRIMARY KEY,
        route_day_id TEXT NOT NULL,
        actual_quantity INTEGER,
        actual_weight_lb REAL,
        driver_notes TEXT,
        status TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE issues (
        issue_id TEXT PRIMARY KEY,
        client_event_id TEXT NOT NULL UNIQUE,
        route_stop_id TEXT NOT NULL,
        route_day_id TEXT NOT NULL,
        issue_type TEXT NOT NULL,
        description TEXT NOT NULL,
        left_behind INTEGER NOT NULL,
        created_at TEXT NOT NULL,
        sync_status TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE sync_outbox (
        event_id TEXT PRIMARY KEY,
        driver_id TEXT NOT NULL,
        route_day_id TEXT NOT NULL,
        route_stop_id TEXT NOT NULL,
        event_type TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        status TEXT NOT NULL,
        retry_count INTEGER NOT NULL DEFAULT 0,
        last_error TEXT,
        creator_record_id TEXT,
        synced_at TEXT,
        next_retry_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE sync_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await _createV2Tables(db);
    await _createV3Tables(db);
  }

  Future<void> _createV2Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS driver_sessions (
        session_id TEXT PRIMARY KEY,
        driver_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        route_day_id TEXT NOT NULL,
        vehicle_id TEXT NOT NULL,
        status TEXT NOT NULL,
        check_in_time TEXT NOT NULL,
        check_out_time TEXT,
        check_in_lat REAL,
        check_in_lng REAL,
        check_out_lat REAL,
        check_out_lng REAL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS break_records (
        break_id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        driver_id TEXT NOT NULL,
        break_type TEXT NOT NULL,
        start_time TEXT NOT NULL,
        end_time TEXT,
        start_lat REAL,
        start_lng REAL,
        end_lat REAL,
        end_lng REAL,
        duration_seconds INTEGER,
        status TEXT NOT NULL,
        notes TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS gps_points_buffer (
        point_id TEXT PRIMARY KEY,
        session_id TEXT NOT NULL,
        driver_id TEXT NOT NULL,
        device_id TEXT NOT NULL,
        route_day_id TEXT NOT NULL,
        latitude REAL NOT NULL,
        longitude REAL NOT NULL,
        accuracy REAL NOT NULL,
        speed REAL,
        heading REAL,
        battery_pct INTEGER,
        network_status TEXT,
        tracking_profile TEXT NOT NULL,
        captured_at TEXT NOT NULL,
        batch_id TEXT,
        upload_status TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS tracking_configs (
        profile_name TEXT PRIMARY KEY,
        config_version INTEGER NOT NULL,
        moving_capture_seconds INTEGER NOT NULL,
        stationary_capture_seconds INTEGER NOT NULL,
        break_capture_seconds INTEGER NOT NULL,
        normal_upload_seconds INTEGER NOT NULL,
        live_capture_seconds INTEGER NOT NULL,
        live_upload_seconds INTEGER NOT NULL,
        max_live_duration_minutes INTEGER NOT NULL,
        geofence_radius_meters INTEGER NOT NULL,
        gps_accuracy_threshold_meters INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS live_tracking_requests (
        request_id TEXT PRIMARY KEY,
        driver_id TEXT NOT NULL,
        requested_by TEXT NOT NULL,
        duration_minutes INTEGER NOT NULL,
        request_time TEXT NOT NULL,
        expiry_time TEXT NOT NULL,
        status TEXT NOT NULL,
        ack_time TEXT,
        activation_time TEXT,
        completion_time TEXT,
        failure_reason TEXT
      )
    ''');
  }

  Future<void> _upgradeToV3(Database db) async {
    const newColumns = [
      'service_type TEXT',
      'site_latitude REAL',
      'site_longitude REAL',
      'not_present_quantity INTEGER',
      'left_behind_quantity INTEGER',
      'defer_reason TEXT',
      'arrived_at TEXT',
      'completed_at TEXT',
      'arrival_latitude REAL',
      'arrival_longitude REAL',
      'arrival_accuracy REAL',
    ];
    for (final colDef in newColumns) {
      try {
        await db.execute('ALTER TABLE route_stops ADD COLUMN $colDef');
      } catch (_) {
        // Column may already exist if created at v3
      }
    }
    await _createV3Tables(db);
  }

  Future<void> _createV3Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS stop_photos (
        photo_id TEXT PRIMARY KEY,
        client_event_id TEXT NOT NULL UNIQUE,
        route_stop_id TEXT NOT NULL,
        route_day_id TEXT NOT NULL,
        driver_id TEXT NOT NULL,
        issue_id TEXT,
        local_file_path TEXT NOT NULL,
        mime_type TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        bucket_name TEXT NOT NULL,
        object_key TEXT NOT NULL,
        created_at TEXT NOT NULL,
        upload_status TEXT NOT NULL,
        last_error TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS stop_execution_history (
        history_id TEXT PRIMARY KEY,
        client_event_id TEXT NOT NULL,
        route_stop_id TEXT NOT NULL,
        route_day_id TEXT NOT NULL,
        driver_id TEXT NOT NULL,
        session_id TEXT,
        event_type TEXT NOT NULL,
        status_after TEXT NOT NULL,
        summary TEXT NOT NULL,
        latitude REAL,
        longitude REAL,
        accuracy_meters REAL,
        created_at TEXT NOT NULL
      )
    ''');
  }

  Future<void> close() async {
    if (_db != null && _db!.isOpen) {
      await _db!.close();
      _db = null;
    }
  }
}
