import 'package:sqflite/sqflite.dart';

import './database_factory_io.dart';

DatabaseFactory getDatabaseFactory() => getPlatformDatabaseFactory();
