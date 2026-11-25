// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'recipe_database.dart';

// ignore_for_file: type=lint
class Recipes extends Table with TableInfo<Recipes, RecipeEntity> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  Recipes(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _boxIdMeta = const VerificationMeta('boxId');
  late final GeneratedColumn<String> boxId = GeneratedColumn<String>(
    'boxId',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _searchTextMeta = const VerificationMeta(
    'searchText',
  );
  late final GeneratedColumn<String> searchText = GeneratedColumn<String>(
    'searchText',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _favoriteMeta = const VerificationMeta(
    'favorite',
  );
  late final GeneratedColumn<bool> favorite = GeneratedColumn<bool>(
    'favorite',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'createdAt',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updatedAt',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _isDeletedMeta = const VerificationMeta(
    'isDeleted',
  );
  late final GeneratedColumn<bool> isDeleted = GeneratedColumn<bool>(
    'isDeleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _pendingSyncMeta = const VerificationMeta(
    'pendingSync',
  );
  late final GeneratedColumn<bool> pendingSync = GeneratedColumn<bool>(
    'pendingSync',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _remoteIdMeta = const VerificationMeta(
    'remoteId',
  );
  late final GeneratedColumn<String> remoteId = GeneratedColumn<String>(
    'remoteId',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    boxId,
    title,
    searchText,
    favorite,
    json,
    createdAt,
    updatedAt,
    isDeleted,
    pendingSync,
    remoteId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'recipes';
  @override
  VerificationContext validateIntegrity(
    Insertable<RecipeEntity> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('boxId')) {
      context.handle(
        _boxIdMeta,
        boxId.isAcceptableOrUnknown(data['boxId']!, _boxIdMeta),
      );
    } else if (isInserting) {
      context.missing(_boxIdMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('searchText')) {
      context.handle(
        _searchTextMeta,
        searchText.isAcceptableOrUnknown(data['searchText']!, _searchTextMeta),
      );
    } else if (isInserting) {
      context.missing(_searchTextMeta);
    }
    if (data.containsKey('favorite')) {
      context.handle(
        _favoriteMeta,
        favorite.isAcceptableOrUnknown(data['favorite']!, _favoriteMeta),
      );
    } else if (isInserting) {
      context.missing(_favoriteMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    if (data.containsKey('createdAt')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['createdAt']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updatedAt')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updatedAt']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('isDeleted')) {
      context.handle(
        _isDeletedMeta,
        isDeleted.isAcceptableOrUnknown(data['isDeleted']!, _isDeletedMeta),
      );
    } else if (isInserting) {
      context.missing(_isDeletedMeta);
    }
    if (data.containsKey('pendingSync')) {
      context.handle(
        _pendingSyncMeta,
        pendingSync.isAcceptableOrUnknown(
          data['pendingSync']!,
          _pendingSyncMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_pendingSyncMeta);
    }
    if (data.containsKey('remoteId')) {
      context.handle(
        _remoteIdMeta,
        remoteId.isAcceptableOrUnknown(data['remoteId']!, _remoteIdMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  RecipeEntity map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RecipeEntity(
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}boxId'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}searchText'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}favorite'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}createdAt'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updatedAt'],
      )!,
      isDeleted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}isDeleted'],
      )!,
      pendingSync: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}pendingSync'],
      )!,
      remoteId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}remoteId'],
      ),
    );
  }

  @override
  Recipes createAlias(String alias) {
    return Recipes(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const ['PRIMARY KEY(id)'];
  @override
  bool get dontWriteConstraints => true;
}

class RecipesCompanion extends UpdateCompanion<RecipeEntity> {
  final Value<String> id;
  final Value<String> boxId;
  final Value<String> title;
  final Value<String> searchText;
  final Value<bool> favorite;
  final Value<String> json;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<bool> isDeleted;
  final Value<bool> pendingSync;
  final Value<String?> remoteId;
  final Value<int> rowid;
  const RecipesCompanion({
    this.id = const Value.absent(),
    this.boxId = const Value.absent(),
    this.title = const Value.absent(),
    this.searchText = const Value.absent(),
    this.favorite = const Value.absent(),
    this.json = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.isDeleted = const Value.absent(),
    this.pendingSync = const Value.absent(),
    this.remoteId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RecipesCompanion.insert({
    required String id,
    required String boxId,
    required String title,
    required String searchText,
    required bool favorite,
    required String json,
    required int createdAt,
    required int updatedAt,
    required bool isDeleted,
    required bool pendingSync,
    this.remoteId = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       boxId = Value(boxId),
       title = Value(title),
       searchText = Value(searchText),
       favorite = Value(favorite),
       json = Value(json),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt),
       isDeleted = Value(isDeleted),
       pendingSync = Value(pendingSync);
  static Insertable<RecipeEntity> custom({
    Expression<String>? id,
    Expression<String>? boxId,
    Expression<String>? title,
    Expression<String>? searchText,
    Expression<bool>? favorite,
    Expression<String>? json,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<bool>? isDeleted,
    Expression<bool>? pendingSync,
    Expression<String>? remoteId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (boxId != null) 'boxId': boxId,
      if (title != null) 'title': title,
      if (searchText != null) 'searchText': searchText,
      if (favorite != null) 'favorite': favorite,
      if (json != null) 'json': json,
      if (createdAt != null) 'createdAt': createdAt,
      if (updatedAt != null) 'updatedAt': updatedAt,
      if (isDeleted != null) 'isDeleted': isDeleted,
      if (pendingSync != null) 'pendingSync': pendingSync,
      if (remoteId != null) 'remoteId': remoteId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RecipesCompanion copyWith({
    Value<String>? id,
    Value<String>? boxId,
    Value<String>? title,
    Value<String>? searchText,
    Value<bool>? favorite,
    Value<String>? json,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<bool>? isDeleted,
    Value<bool>? pendingSync,
    Value<String?>? remoteId,
    Value<int>? rowid,
  }) {
    return RecipesCompanion(
      id: id ?? this.id,
      boxId: boxId ?? this.boxId,
      title: title ?? this.title,
      searchText: searchText ?? this.searchText,
      favorite: favorite ?? this.favorite,
      json: json ?? this.json,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      pendingSync: pendingSync ?? this.pendingSync,
      remoteId: remoteId ?? this.remoteId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (boxId.present) {
      map['boxId'] = Variable<String>(boxId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (searchText.present) {
      map['searchText'] = Variable<String>(searchText.value);
    }
    if (favorite.present) {
      map['favorite'] = Variable<bool>(favorite.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (createdAt.present) {
      map['createdAt'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updatedAt'] = Variable<int>(updatedAt.value);
    }
    if (isDeleted.present) {
      map['isDeleted'] = Variable<bool>(isDeleted.value);
    }
    if (pendingSync.present) {
      map['pendingSync'] = Variable<bool>(pendingSync.value);
    }
    if (remoteId.present) {
      map['remoteId'] = Variable<String>(remoteId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RecipesCompanion(')
          ..write('id: $id, ')
          ..write('boxId: $boxId, ')
          ..write('title: $title, ')
          ..write('searchText: $searchText, ')
          ..write('favorite: $favorite, ')
          ..write('json: $json, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('isDeleted: $isDeleted, ')
          ..write('pendingSync: $pendingSync, ')
          ..write('remoteId: $remoteId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class Pantry extends Table with TableInfo<Pantry, PantryEntity> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  Pantry(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  late final GeneratedColumnWithTypeConverter<PantryCategory, String> category =
      GeneratedColumn<String>(
        'category',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
        $customConstraints: 'NOT NULL',
      ).withConverter<PantryCategory>(Pantry.$convertercategory);
  late final GeneratedColumnWithTypeConverter<PantryLevel, String> level =
      GeneratedColumn<String>(
        'level',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
        $customConstraints: 'NOT NULL',
      ).withConverter<PantryLevel>(Pantry.$converterlevel);
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _usesSinceRestockMeta = const VerificationMeta(
    'usesSinceRestock',
  );
  late final GeneratedColumn<int> usesSinceRestock = GeneratedColumn<int>(
    'usesSinceRestock',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updatedAt',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _isDeletedMeta = const VerificationMeta(
    'isDeleted',
  );
  late final GeneratedColumn<bool> isDeleted = GeneratedColumn<bool>(
    'isDeleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _pendingSyncMeta = const VerificationMeta(
    'pendingSync',
  );
  late final GeneratedColumn<bool> pendingSync = GeneratedColumn<bool>(
    'pendingSync',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _fractionMeta = const VerificationMeta(
    'fraction',
  );
  late final GeneratedColumn<double> fraction = GeneratedColumn<double>(
    'fraction',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    $customConstraints: 'NOT NULL DEFAULT 1.0',
    defaultValue: const CustomExpression('1.0'),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    category,
    level,
    note,
    usesSinceRestock,
    updatedAt,
    isDeleted,
    pendingSync,
    fraction,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'pantry';
  @override
  VerificationContext validateIntegrity(
    Insertable<PantryEntity> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    }
    if (data.containsKey('usesSinceRestock')) {
      context.handle(
        _usesSinceRestockMeta,
        usesSinceRestock.isAcceptableOrUnknown(
          data['usesSinceRestock']!,
          _usesSinceRestockMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_usesSinceRestockMeta);
    }
    if (data.containsKey('updatedAt')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updatedAt']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('isDeleted')) {
      context.handle(
        _isDeletedMeta,
        isDeleted.isAcceptableOrUnknown(data['isDeleted']!, _isDeletedMeta),
      );
    } else if (isInserting) {
      context.missing(_isDeletedMeta);
    }
    if (data.containsKey('pendingSync')) {
      context.handle(
        _pendingSyncMeta,
        pendingSync.isAcceptableOrUnknown(
          data['pendingSync']!,
          _pendingSyncMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_pendingSyncMeta);
    }
    if (data.containsKey('fraction')) {
      context.handle(
        _fractionMeta,
        fraction.isAcceptableOrUnknown(data['fraction']!, _fractionMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  PantryEntity map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PantryEntity(
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      Pantry.$convertercategory.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}category'],
        )!,
      ),
      Pantry.$converterlevel.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}level'],
        )!,
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}usesSinceRestock'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updatedAt'],
      )!,
      isDeleted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}isDeleted'],
      )!,
      pendingSync: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}pendingSync'],
      )!,
      fraction: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}fraction'],
      )!,
    );
  }

  @override
  Pantry createAlias(String alias) {
    return Pantry(attachedDatabase, alias);
  }

  static TypeConverter<PantryCategory, String> $convertercategory =
      const PantryCategoryConverter();
  static TypeConverter<PantryLevel, String> $converterlevel =
      const PantryLevelConverter();
  @override
  List<String> get customConstraints => const ['PRIMARY KEY(id)'];
  @override
  bool get dontWriteConstraints => true;
}

class PantryCompanion extends UpdateCompanion<PantryEntity> {
  final Value<String> id;
  final Value<String> name;
  final Value<PantryCategory> category;
  final Value<PantryLevel> level;
  final Value<String?> note;
  final Value<int> usesSinceRestock;
  final Value<int> updatedAt;
  final Value<bool> isDeleted;
  final Value<bool> pendingSync;
  final Value<double> fraction;
  final Value<int> rowid;
  const PantryCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.category = const Value.absent(),
    this.level = const Value.absent(),
    this.note = const Value.absent(),
    this.usesSinceRestock = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.isDeleted = const Value.absent(),
    this.pendingSync = const Value.absent(),
    this.fraction = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PantryCompanion.insert({
    required String id,
    required String name,
    required PantryCategory category,
    required PantryLevel level,
    this.note = const Value.absent(),
    required int usesSinceRestock,
    required int updatedAt,
    required bool isDeleted,
    required bool pendingSync,
    this.fraction = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       category = Value(category),
       level = Value(level),
       usesSinceRestock = Value(usesSinceRestock),
       updatedAt = Value(updatedAt),
       isDeleted = Value(isDeleted),
       pendingSync = Value(pendingSync);
  static Insertable<PantryEntity> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? category,
    Expression<String>? level,
    Expression<String>? note,
    Expression<int>? usesSinceRestock,
    Expression<int>? updatedAt,
    Expression<bool>? isDeleted,
    Expression<bool>? pendingSync,
    Expression<double>? fraction,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (category != null) 'category': category,
      if (level != null) 'level': level,
      if (note != null) 'note': note,
      if (usesSinceRestock != null) 'usesSinceRestock': usesSinceRestock,
      if (updatedAt != null) 'updatedAt': updatedAt,
      if (isDeleted != null) 'isDeleted': isDeleted,
      if (pendingSync != null) 'pendingSync': pendingSync,
      if (fraction != null) 'fraction': fraction,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PantryCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<PantryCategory>? category,
    Value<PantryLevel>? level,
    Value<String?>? note,
    Value<int>? usesSinceRestock,
    Value<int>? updatedAt,
    Value<bool>? isDeleted,
    Value<bool>? pendingSync,
    Value<double>? fraction,
    Value<int>? rowid,
  }) {
    return PantryCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      level: level ?? this.level,
      note: note ?? this.note,
      usesSinceRestock: usesSinceRestock ?? this.usesSinceRestock,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      pendingSync: pendingSync ?? this.pendingSync,
      fraction: fraction ?? this.fraction,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (category.present) {
      map['category'] = Variable<String>(
        Pantry.$convertercategory.toSql(category.value),
      );
    }
    if (level.present) {
      map['level'] = Variable<String>(
        Pantry.$converterlevel.toSql(level.value),
      );
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (usesSinceRestock.present) {
      map['usesSinceRestock'] = Variable<int>(usesSinceRestock.value);
    }
    if (updatedAt.present) {
      map['updatedAt'] = Variable<int>(updatedAt.value);
    }
    if (isDeleted.present) {
      map['isDeleted'] = Variable<bool>(isDeleted.value);
    }
    if (pendingSync.present) {
      map['pendingSync'] = Variable<bool>(pendingSync.value);
    }
    if (fraction.present) {
      map['fraction'] = Variable<double>(fraction.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PantryCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('category: $category, ')
          ..write('level: $level, ')
          ..write('note: $note, ')
          ..write('usesSinceRestock: $usesSinceRestock, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('isDeleted: $isDeleted, ')
          ..write('pendingSync: $pendingSync, ')
          ..write('fraction: $fraction, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class Plan extends Table with TableInfo<Plan, PlanEntity> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  Plan(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _epochDayMeta = const VerificationMeta(
    'epochDay',
  );
  late final GeneratedColumn<int> epochDay = GeneratedColumn<int>(
    'epochDay',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  late final GeneratedColumnWithTypeConverter<PlanKind, String> kind =
      GeneratedColumn<String>(
        'kind',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: true,
        $customConstraints: 'NOT NULL',
      ).withConverter<PlanKind>(Plan.$converterkind);
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _recipeIdMeta = const VerificationMeta(
    'recipeId',
  );
  late final GeneratedColumn<String> recipeId = GeneratedColumn<String>(
    'recipeId',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _servingsMeta = const VerificationMeta(
    'servings',
  );
  late final GeneratedColumn<int> servings = GeneratedColumn<int>(
    'servings',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _makesExtraMeta = const VerificationMeta(
    'makesExtra',
  );
  late final GeneratedColumn<bool> makesExtra = GeneratedColumn<bool>(
    'makesExtra',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updatedAt',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _isDeletedMeta = const VerificationMeta(
    'isDeleted',
  );
  late final GeneratedColumn<bool> isDeleted = GeneratedColumn<bool>(
    'isDeleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _pendingSyncMeta = const VerificationMeta(
    'pendingSync',
  );
  late final GeneratedColumn<bool> pendingSync = GeneratedColumn<bool>(
    'pendingSync',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  late final GeneratedColumnWithTypeConverter<MealSlot?, String> course =
      GeneratedColumn<String>(
        'course',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
        $customConstraints: '',
      ).withConverter<MealSlot?>(Plan.$convertercoursen);
  @override
  List<GeneratedColumn> get $columns => [
    id,
    epochDay,
    kind,
    title,
    recipeId,
    servings,
    note,
    makesExtra,
    updatedAt,
    isDeleted,
    pendingSync,
    course,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'plan';
  @override
  VerificationContext validateIntegrity(
    Insertable<PlanEntity> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('epochDay')) {
      context.handle(
        _epochDayMeta,
        epochDay.isAcceptableOrUnknown(data['epochDay']!, _epochDayMeta),
      );
    } else if (isInserting) {
      context.missing(_epochDayMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('recipeId')) {
      context.handle(
        _recipeIdMeta,
        recipeId.isAcceptableOrUnknown(data['recipeId']!, _recipeIdMeta),
      );
    }
    if (data.containsKey('servings')) {
      context.handle(
        _servingsMeta,
        servings.isAcceptableOrUnknown(data['servings']!, _servingsMeta),
      );
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    }
    if (data.containsKey('makesExtra')) {
      context.handle(
        _makesExtraMeta,
        makesExtra.isAcceptableOrUnknown(data['makesExtra']!, _makesExtraMeta),
      );
    } else if (isInserting) {
      context.missing(_makesExtraMeta);
    }
    if (data.containsKey('updatedAt')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updatedAt']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('isDeleted')) {
      context.handle(
        _isDeletedMeta,
        isDeleted.isAcceptableOrUnknown(data['isDeleted']!, _isDeletedMeta),
      );
    } else if (isInserting) {
      context.missing(_isDeletedMeta);
    }
    if (data.containsKey('pendingSync')) {
      context.handle(
        _pendingSyncMeta,
        pendingSync.isAcceptableOrUnknown(
          data['pendingSync']!,
          _pendingSyncMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_pendingSyncMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  PlanEntity map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PlanEntity(
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}epochDay'],
      )!,
      Plan.$converterkind.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}kind'],
        )!,
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recipeId'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}servings'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}makesExtra'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updatedAt'],
      )!,
      isDeleted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}isDeleted'],
      )!,
      pendingSync: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}pendingSync'],
      )!,
      course: Plan.$convertercoursen.fromSql(
        attachedDatabase.typeMapping.read(
          DriftSqlType.string,
          data['${effectivePrefix}course'],
        ),
      ),
    );
  }

  @override
  Plan createAlias(String alias) {
    return Plan(attachedDatabase, alias);
  }

  static TypeConverter<PlanKind, String> $converterkind =
      const PlanKindConverter();
  static TypeConverter<MealSlot, String> $convertercourse =
      const MealSlotConverter();
  static TypeConverter<MealSlot?, String?> $convertercoursen =
      NullAwareTypeConverter.wrap($convertercourse);
  @override
  List<String> get customConstraints => const ['PRIMARY KEY(id)'];
  @override
  bool get dontWriteConstraints => true;
}

class PlanCompanion extends UpdateCompanion<PlanEntity> {
  final Value<String> id;
  final Value<int> epochDay;
  final Value<PlanKind> kind;
  final Value<String> title;
  final Value<String?> recipeId;
  final Value<int?> servings;
  final Value<String?> note;
  final Value<bool> makesExtra;
  final Value<int> updatedAt;
  final Value<bool> isDeleted;
  final Value<bool> pendingSync;
  final Value<MealSlot?> course;
  final Value<int> rowid;
  const PlanCompanion({
    this.id = const Value.absent(),
    this.epochDay = const Value.absent(),
    this.kind = const Value.absent(),
    this.title = const Value.absent(),
    this.recipeId = const Value.absent(),
    this.servings = const Value.absent(),
    this.note = const Value.absent(),
    this.makesExtra = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.isDeleted = const Value.absent(),
    this.pendingSync = const Value.absent(),
    this.course = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PlanCompanion.insert({
    required String id,
    required int epochDay,
    required PlanKind kind,
    required String title,
    this.recipeId = const Value.absent(),
    this.servings = const Value.absent(),
    this.note = const Value.absent(),
    required bool makesExtra,
    required int updatedAt,
    required bool isDeleted,
    required bool pendingSync,
    this.course = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       epochDay = Value(epochDay),
       kind = Value(kind),
       title = Value(title),
       makesExtra = Value(makesExtra),
       updatedAt = Value(updatedAt),
       isDeleted = Value(isDeleted),
       pendingSync = Value(pendingSync);
  static Insertable<PlanEntity> custom({
    Expression<String>? id,
    Expression<int>? epochDay,
    Expression<String>? kind,
    Expression<String>? title,
    Expression<String>? recipeId,
    Expression<int>? servings,
    Expression<String>? note,
    Expression<bool>? makesExtra,
    Expression<int>? updatedAt,
    Expression<bool>? isDeleted,
    Expression<bool>? pendingSync,
    Expression<String>? course,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (epochDay != null) 'epochDay': epochDay,
      if (kind != null) 'kind': kind,
      if (title != null) 'title': title,
      if (recipeId != null) 'recipeId': recipeId,
      if (servings != null) 'servings': servings,
      if (note != null) 'note': note,
      if (makesExtra != null) 'makesExtra': makesExtra,
      if (updatedAt != null) 'updatedAt': updatedAt,
      if (isDeleted != null) 'isDeleted': isDeleted,
      if (pendingSync != null) 'pendingSync': pendingSync,
      if (course != null) 'course': course,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PlanCompanion copyWith({
    Value<String>? id,
    Value<int>? epochDay,
    Value<PlanKind>? kind,
    Value<String>? title,
    Value<String?>? recipeId,
    Value<int?>? servings,
    Value<String?>? note,
    Value<bool>? makesExtra,
    Value<int>? updatedAt,
    Value<bool>? isDeleted,
    Value<bool>? pendingSync,
    Value<MealSlot?>? course,
    Value<int>? rowid,
  }) {
    return PlanCompanion(
      id: id ?? this.id,
      epochDay: epochDay ?? this.epochDay,
      kind: kind ?? this.kind,
      title: title ?? this.title,
      recipeId: recipeId ?? this.recipeId,
      servings: servings ?? this.servings,
      note: note ?? this.note,
      makesExtra: makesExtra ?? this.makesExtra,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      pendingSync: pendingSync ?? this.pendingSync,
      course: course ?? this.course,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (epochDay.present) {
      map['epochDay'] = Variable<int>(epochDay.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(Plan.$converterkind.toSql(kind.value));
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (recipeId.present) {
      map['recipeId'] = Variable<String>(recipeId.value);
    }
    if (servings.present) {
      map['servings'] = Variable<int>(servings.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (makesExtra.present) {
      map['makesExtra'] = Variable<bool>(makesExtra.value);
    }
    if (updatedAt.present) {
      map['updatedAt'] = Variable<int>(updatedAt.value);
    }
    if (isDeleted.present) {
      map['isDeleted'] = Variable<bool>(isDeleted.value);
    }
    if (pendingSync.present) {
      map['pendingSync'] = Variable<bool>(pendingSync.value);
    }
    if (course.present) {
      map['course'] = Variable<String>(
        Plan.$convertercoursen.toSql(course.value),
      );
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PlanCompanion(')
          ..write('id: $id, ')
          ..write('epochDay: $epochDay, ')
          ..write('kind: $kind, ')
          ..write('title: $title, ')
          ..write('recipeId: $recipeId, ')
          ..write('servings: $servings, ')
          ..write('note: $note, ')
          ..write('makesExtra: $makesExtra, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('isDeleted: $isDeleted, ')
          ..write('pendingSync: $pendingSync, ')
          ..write('course: $course, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class Grocery extends Table with TableInfo<Grocery, GroceryEntity> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  Grocery(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _checkedMeta = const VerificationMeta(
    'checked',
  );
  late final GeneratedColumn<bool> checked = GeneratedColumn<bool>(
    'checked',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _sortOrderMeta = const VerificationMeta(
    'sortOrder',
  );
  late final GeneratedColumn<int> sortOrder = GeneratedColumn<int>(
    'sortOrder',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updatedAt',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _isDeletedMeta = const VerificationMeta(
    'isDeleted',
  );
  late final GeneratedColumn<bool> isDeleted = GeneratedColumn<bool>(
    'isDeleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _pendingSyncMeta = const VerificationMeta(
    'pendingSync',
  );
  late final GeneratedColumn<bool> pendingSync = GeneratedColumn<bool>(
    'pendingSync',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    checked,
    sortOrder,
    json,
    updatedAt,
    isDeleted,
    pendingSync,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'grocery';
  @override
  VerificationContext validateIntegrity(
    Insertable<GroceryEntity> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('checked')) {
      context.handle(
        _checkedMeta,
        checked.isAcceptableOrUnknown(data['checked']!, _checkedMeta),
      );
    } else if (isInserting) {
      context.missing(_checkedMeta);
    }
    if (data.containsKey('sortOrder')) {
      context.handle(
        _sortOrderMeta,
        sortOrder.isAcceptableOrUnknown(data['sortOrder']!, _sortOrderMeta),
      );
    } else if (isInserting) {
      context.missing(_sortOrderMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    if (data.containsKey('updatedAt')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updatedAt']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('isDeleted')) {
      context.handle(
        _isDeletedMeta,
        isDeleted.isAcceptableOrUnknown(data['isDeleted']!, _isDeletedMeta),
      );
    } else if (isInserting) {
      context.missing(_isDeletedMeta);
    }
    if (data.containsKey('pendingSync')) {
      context.handle(
        _pendingSyncMeta,
        pendingSync.isAcceptableOrUnknown(
          data['pendingSync']!,
          _pendingSyncMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_pendingSyncMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  GroceryEntity map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return GroceryEntity(
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}checked'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sortOrder'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updatedAt'],
      )!,
      isDeleted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}isDeleted'],
      )!,
      pendingSync: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}pendingSync'],
      )!,
    );
  }

  @override
  Grocery createAlias(String alias) {
    return Grocery(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const ['PRIMARY KEY(id)'];
  @override
  bool get dontWriteConstraints => true;
}

class GroceryCompanion extends UpdateCompanion<GroceryEntity> {
  final Value<String> id;
  final Value<bool> checked;
  final Value<int> sortOrder;
  final Value<String> json;
  final Value<int> updatedAt;
  final Value<bool> isDeleted;
  final Value<bool> pendingSync;
  final Value<int> rowid;
  const GroceryCompanion({
    this.id = const Value.absent(),
    this.checked = const Value.absent(),
    this.sortOrder = const Value.absent(),
    this.json = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.isDeleted = const Value.absent(),
    this.pendingSync = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GroceryCompanion.insert({
    required String id,
    required bool checked,
    required int sortOrder,
    required String json,
    required int updatedAt,
    required bool isDeleted,
    required bool pendingSync,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       checked = Value(checked),
       sortOrder = Value(sortOrder),
       json = Value(json),
       updatedAt = Value(updatedAt),
       isDeleted = Value(isDeleted),
       pendingSync = Value(pendingSync);
  static Insertable<GroceryEntity> custom({
    Expression<String>? id,
    Expression<bool>? checked,
    Expression<int>? sortOrder,
    Expression<String>? json,
    Expression<int>? updatedAt,
    Expression<bool>? isDeleted,
    Expression<bool>? pendingSync,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (checked != null) 'checked': checked,
      if (sortOrder != null) 'sortOrder': sortOrder,
      if (json != null) 'json': json,
      if (updatedAt != null) 'updatedAt': updatedAt,
      if (isDeleted != null) 'isDeleted': isDeleted,
      if (pendingSync != null) 'pendingSync': pendingSync,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GroceryCompanion copyWith({
    Value<String>? id,
    Value<bool>? checked,
    Value<int>? sortOrder,
    Value<String>? json,
    Value<int>? updatedAt,
    Value<bool>? isDeleted,
    Value<bool>? pendingSync,
    Value<int>? rowid,
  }) {
    return GroceryCompanion(
      id: id ?? this.id,
      checked: checked ?? this.checked,
      sortOrder: sortOrder ?? this.sortOrder,
      json: json ?? this.json,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      pendingSync: pendingSync ?? this.pendingSync,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (checked.present) {
      map['checked'] = Variable<bool>(checked.value);
    }
    if (sortOrder.present) {
      map['sortOrder'] = Variable<int>(sortOrder.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (updatedAt.present) {
      map['updatedAt'] = Variable<int>(updatedAt.value);
    }
    if (isDeleted.present) {
      map['isDeleted'] = Variable<bool>(isDeleted.value);
    }
    if (pendingSync.present) {
      map['pendingSync'] = Variable<bool>(pendingSync.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GroceryCompanion(')
          ..write('id: $id, ')
          ..write('checked: $checked, ')
          ..write('sortOrder: $sortOrder, ')
          ..write('json: $json, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('isDeleted: $isDeleted, ')
          ..write('pendingSync: $pendingSync, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class CookLog extends Table with TableInfo<CookLog, CookLogEntity> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  CookLog(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _recipeIdMeta = const VerificationMeta(
    'recipeId',
  );
  late final GeneratedColumn<String> recipeId = GeneratedColumn<String>(
    'recipeId',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _cookedAtMeta = const VerificationMeta(
    'cookedAt',
  );
  late final GeneratedColumn<int> cookedAt = GeneratedColumn<int>(
    'cookedAt',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _ratingMeta = const VerificationMeta('rating');
  late final GeneratedColumn<int> rating = GeneratedColumn<int>(
    'rating',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _photoMeta = const VerificationMeta('photo');
  late final GeneratedColumn<String> photo = GeneratedColumn<String>(
    'photo',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _photoRefMeta = const VerificationMeta(
    'photoRef',
  );
  late final GeneratedColumn<String> photoRef = GeneratedColumn<String>(
    'photoRef',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _ownerUidMeta = const VerificationMeta(
    'ownerUid',
  );
  late final GeneratedColumn<String> ownerUid = GeneratedColumn<String>(
    'ownerUid',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    recipeId,
    cookedAt,
    rating,
    note,
    photo,
    photoRef,
    ownerUid,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'cook_log';
  @override
  VerificationContext validateIntegrity(
    Insertable<CookLogEntity> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('recipeId')) {
      context.handle(
        _recipeIdMeta,
        recipeId.isAcceptableOrUnknown(data['recipeId']!, _recipeIdMeta),
      );
    } else if (isInserting) {
      context.missing(_recipeIdMeta);
    }
    if (data.containsKey('cookedAt')) {
      context.handle(
        _cookedAtMeta,
        cookedAt.isAcceptableOrUnknown(data['cookedAt']!, _cookedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_cookedAtMeta);
    }
    if (data.containsKey('rating')) {
      context.handle(
        _ratingMeta,
        rating.isAcceptableOrUnknown(data['rating']!, _ratingMeta),
      );
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    }
    if (data.containsKey('photo')) {
      context.handle(
        _photoMeta,
        photo.isAcceptableOrUnknown(data['photo']!, _photoMeta),
      );
    }
    if (data.containsKey('photoRef')) {
      context.handle(
        _photoRefMeta,
        photoRef.isAcceptableOrUnknown(data['photoRef']!, _photoRefMeta),
      );
    }
    if (data.containsKey('ownerUid')) {
      context.handle(
        _ownerUidMeta,
        ownerUid.isAcceptableOrUnknown(data['ownerUid']!, _ownerUidMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  CookLogEntity map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CookLogEntity(
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recipeId'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}cookedAt'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}rating'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}photo'],
      ),
      photoRef: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}photoRef'],
      ),
      ownerUid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ownerUid'],
      ),
    );
  }

  @override
  CookLog createAlias(String alias) {
    return CookLog(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const ['PRIMARY KEY(id)'];
  @override
  bool get dontWriteConstraints => true;
}

class CookLogCompanion extends UpdateCompanion<CookLogEntity> {
  final Value<String> id;
  final Value<String> recipeId;
  final Value<int> cookedAt;
  final Value<int?> rating;
  final Value<String?> note;
  final Value<String?> photo;
  final Value<String?> photoRef;
  final Value<String?> ownerUid;
  final Value<int> rowid;
  const CookLogCompanion({
    this.id = const Value.absent(),
    this.recipeId = const Value.absent(),
    this.cookedAt = const Value.absent(),
    this.rating = const Value.absent(),
    this.note = const Value.absent(),
    this.photo = const Value.absent(),
    this.photoRef = const Value.absent(),
    this.ownerUid = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CookLogCompanion.insert({
    required String id,
    required String recipeId,
    required int cookedAt,
    this.rating = const Value.absent(),
    this.note = const Value.absent(),
    this.photo = const Value.absent(),
    this.photoRef = const Value.absent(),
    this.ownerUid = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       recipeId = Value(recipeId),
       cookedAt = Value(cookedAt);
  static Insertable<CookLogEntity> custom({
    Expression<String>? id,
    Expression<String>? recipeId,
    Expression<int>? cookedAt,
    Expression<int>? rating,
    Expression<String>? note,
    Expression<String>? photo,
    Expression<String>? photoRef,
    Expression<String>? ownerUid,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (recipeId != null) 'recipeId': recipeId,
      if (cookedAt != null) 'cookedAt': cookedAt,
      if (rating != null) 'rating': rating,
      if (note != null) 'note': note,
      if (photo != null) 'photo': photo,
      if (photoRef != null) 'photoRef': photoRef,
      if (ownerUid != null) 'ownerUid': ownerUid,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CookLogCompanion copyWith({
    Value<String>? id,
    Value<String>? recipeId,
    Value<int>? cookedAt,
    Value<int?>? rating,
    Value<String?>? note,
    Value<String?>? photo,
    Value<String?>? photoRef,
    Value<String?>? ownerUid,
    Value<int>? rowid,
  }) {
    return CookLogCompanion(
      id: id ?? this.id,
      recipeId: recipeId ?? this.recipeId,
      cookedAt: cookedAt ?? this.cookedAt,
      rating: rating ?? this.rating,
      note: note ?? this.note,
      photo: photo ?? this.photo,
      photoRef: photoRef ?? this.photoRef,
      ownerUid: ownerUid ?? this.ownerUid,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (recipeId.present) {
      map['recipeId'] = Variable<String>(recipeId.value);
    }
    if (cookedAt.present) {
      map['cookedAt'] = Variable<int>(cookedAt.value);
    }
    if (rating.present) {
      map['rating'] = Variable<int>(rating.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (photo.present) {
      map['photo'] = Variable<String>(photo.value);
    }
    if (photoRef.present) {
      map['photoRef'] = Variable<String>(photoRef.value);
    }
    if (ownerUid.present) {
      map['ownerUid'] = Variable<String>(ownerUid.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CookLogCompanion(')
          ..write('id: $id, ')
          ..write('recipeId: $recipeId, ')
          ..write('cookedAt: $cookedAt, ')
          ..write('rating: $rating, ')
          ..write('note: $note, ')
          ..write('photo: $photo, ')
          ..write('photoRef: $photoRef, ')
          ..write('ownerUid: $ownerUid, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class MealTrains extends Table with TableInfo<MealTrains, MealTrainEntity> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  MealTrains(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _groupIdMeta = const VerificationMeta(
    'groupId',
  );
  late final GeneratedColumn<String> groupId = GeneratedColumn<String>(
    'groupId',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _organizerUidMeta = const VerificationMeta(
    'organizerUid',
  );
  late final GeneratedColumn<String> organizerUid = GeneratedColumn<String>(
    'organizerUid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _recipientNameMeta = const VerificationMeta(
    'recipientName',
  );
  late final GeneratedColumn<String> recipientName = GeneratedColumn<String>(
    'recipientName',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _addressMeta = const VerificationMeta(
    'address',
  );
  late final GeneratedColumn<String> address = GeneratedColumn<String>(
    'address',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _dropoffWindowMeta = const VerificationMeta(
    'dropoffWindow',
  );
  late final GeneratedColumn<String> dropoffWindow = GeneratedColumn<String>(
    'dropoffWindow',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _householdSizeMeta = const VerificationMeta(
    'householdSize',
  );
  late final GeneratedColumn<int> householdSize = GeneratedColumn<int>(
    'householdSize',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _allergiesMeta = const VerificationMeta(
    'allergies',
  );
  late final GeneratedColumn<String> allergies = GeneratedColumn<String>(
    'allergies',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _notesMeta = const VerificationMeta('notes');
  late final GeneratedColumn<String> notes = GeneratedColumn<String>(
    'notes',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _startEpochDayMeta = const VerificationMeta(
    'startEpochDay',
  );
  late final GeneratedColumn<int> startEpochDay = GeneratedColumn<int>(
    'startEpochDay',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _endEpochDayMeta = const VerificationMeta(
    'endEpochDay',
  );
  late final GeneratedColumn<int> endEpochDay = GeneratedColumn<int>(
    'endEpochDay',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _daysNeededMaskMeta = const VerificationMeta(
    'daysNeededMask',
  );
  late final GeneratedColumn<int> daysNeededMask = GeneratedColumn<int>(
    'daysNeededMask',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _giftCardOkMeta = const VerificationMeta(
    'giftCardOk',
  );
  late final GeneratedColumn<bool> giftCardOk = GeneratedColumn<bool>(
    'giftCardOk',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'createdAt',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updatedAt',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _isDeletedMeta = const VerificationMeta(
    'isDeleted',
  );
  late final GeneratedColumn<bool> isDeleted = GeneratedColumn<bool>(
    'isDeleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _pendingSyncMeta = const VerificationMeta(
    'pendingSync',
  );
  late final GeneratedColumn<bool> pendingSync = GeneratedColumn<bool>(
    'pendingSync',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _remoteIdMeta = const VerificationMeta(
    'remoteId',
  );
  late final GeneratedColumn<String> remoteId = GeneratedColumn<String>(
    'remoteId',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    groupId,
    organizerUid,
    recipientName,
    address,
    dropoffWindow,
    householdSize,
    allergies,
    notes,
    startEpochDay,
    endEpochDay,
    daysNeededMask,
    giftCardOk,
    createdAt,
    updatedAt,
    isDeleted,
    pendingSync,
    remoteId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'meal_trains';
  @override
  VerificationContext validateIntegrity(
    Insertable<MealTrainEntity> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('groupId')) {
      context.handle(
        _groupIdMeta,
        groupId.isAcceptableOrUnknown(data['groupId']!, _groupIdMeta),
      );
    } else if (isInserting) {
      context.missing(_groupIdMeta);
    }
    if (data.containsKey('organizerUid')) {
      context.handle(
        _organizerUidMeta,
        organizerUid.isAcceptableOrUnknown(
          data['organizerUid']!,
          _organizerUidMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_organizerUidMeta);
    }
    if (data.containsKey('recipientName')) {
      context.handle(
        _recipientNameMeta,
        recipientName.isAcceptableOrUnknown(
          data['recipientName']!,
          _recipientNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_recipientNameMeta);
    }
    if (data.containsKey('address')) {
      context.handle(
        _addressMeta,
        address.isAcceptableOrUnknown(data['address']!, _addressMeta),
      );
    }
    if (data.containsKey('dropoffWindow')) {
      context.handle(
        _dropoffWindowMeta,
        dropoffWindow.isAcceptableOrUnknown(
          data['dropoffWindow']!,
          _dropoffWindowMeta,
        ),
      );
    }
    if (data.containsKey('householdSize')) {
      context.handle(
        _householdSizeMeta,
        householdSize.isAcceptableOrUnknown(
          data['householdSize']!,
          _householdSizeMeta,
        ),
      );
    }
    if (data.containsKey('allergies')) {
      context.handle(
        _allergiesMeta,
        allergies.isAcceptableOrUnknown(data['allergies']!, _allergiesMeta),
      );
    }
    if (data.containsKey('notes')) {
      context.handle(
        _notesMeta,
        notes.isAcceptableOrUnknown(data['notes']!, _notesMeta),
      );
    }
    if (data.containsKey('startEpochDay')) {
      context.handle(
        _startEpochDayMeta,
        startEpochDay.isAcceptableOrUnknown(
          data['startEpochDay']!,
          _startEpochDayMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_startEpochDayMeta);
    }
    if (data.containsKey('endEpochDay')) {
      context.handle(
        _endEpochDayMeta,
        endEpochDay.isAcceptableOrUnknown(
          data['endEpochDay']!,
          _endEpochDayMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_endEpochDayMeta);
    }
    if (data.containsKey('daysNeededMask')) {
      context.handle(
        _daysNeededMaskMeta,
        daysNeededMask.isAcceptableOrUnknown(
          data['daysNeededMask']!,
          _daysNeededMaskMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_daysNeededMaskMeta);
    }
    if (data.containsKey('giftCardOk')) {
      context.handle(
        _giftCardOkMeta,
        giftCardOk.isAcceptableOrUnknown(data['giftCardOk']!, _giftCardOkMeta),
      );
    } else if (isInserting) {
      context.missing(_giftCardOkMeta);
    }
    if (data.containsKey('createdAt')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['createdAt']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updatedAt')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updatedAt']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('isDeleted')) {
      context.handle(
        _isDeletedMeta,
        isDeleted.isAcceptableOrUnknown(data['isDeleted']!, _isDeletedMeta),
      );
    } else if (isInserting) {
      context.missing(_isDeletedMeta);
    }
    if (data.containsKey('pendingSync')) {
      context.handle(
        _pendingSyncMeta,
        pendingSync.isAcceptableOrUnknown(
          data['pendingSync']!,
          _pendingSyncMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_pendingSyncMeta);
    }
    if (data.containsKey('remoteId')) {
      context.handle(
        _remoteIdMeta,
        remoteId.isAcceptableOrUnknown(data['remoteId']!, _remoteIdMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  MealTrainEntity map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MealTrainEntity(
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}groupId'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}organizerUid'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recipientName'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}address'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}dropoffWindow'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}householdSize'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}allergies'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notes'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}startEpochDay'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}endEpochDay'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}daysNeededMask'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}giftCardOk'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}createdAt'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updatedAt'],
      )!,
      isDeleted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}isDeleted'],
      )!,
      pendingSync: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}pendingSync'],
      )!,
      remoteId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}remoteId'],
      ),
    );
  }

  @override
  MealTrains createAlias(String alias) {
    return MealTrains(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const ['PRIMARY KEY(id)'];
  @override
  bool get dontWriteConstraints => true;
}

class MealTrainsCompanion extends UpdateCompanion<MealTrainEntity> {
  final Value<String> id;
  final Value<String> groupId;
  final Value<String> organizerUid;
  final Value<String> recipientName;
  final Value<String?> address;
  final Value<String?> dropoffWindow;
  final Value<int?> householdSize;
  final Value<String?> allergies;
  final Value<String?> notes;
  final Value<int> startEpochDay;
  final Value<int> endEpochDay;
  final Value<int> daysNeededMask;
  final Value<bool> giftCardOk;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<bool> isDeleted;
  final Value<bool> pendingSync;
  final Value<String?> remoteId;
  final Value<int> rowid;
  const MealTrainsCompanion({
    this.id = const Value.absent(),
    this.groupId = const Value.absent(),
    this.organizerUid = const Value.absent(),
    this.recipientName = const Value.absent(),
    this.address = const Value.absent(),
    this.dropoffWindow = const Value.absent(),
    this.householdSize = const Value.absent(),
    this.allergies = const Value.absent(),
    this.notes = const Value.absent(),
    this.startEpochDay = const Value.absent(),
    this.endEpochDay = const Value.absent(),
    this.daysNeededMask = const Value.absent(),
    this.giftCardOk = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.isDeleted = const Value.absent(),
    this.pendingSync = const Value.absent(),
    this.remoteId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MealTrainsCompanion.insert({
    required String id,
    required String groupId,
    required String organizerUid,
    required String recipientName,
    this.address = const Value.absent(),
    this.dropoffWindow = const Value.absent(),
    this.householdSize = const Value.absent(),
    this.allergies = const Value.absent(),
    this.notes = const Value.absent(),
    required int startEpochDay,
    required int endEpochDay,
    required int daysNeededMask,
    required bool giftCardOk,
    required int createdAt,
    required int updatedAt,
    required bool isDeleted,
    required bool pendingSync,
    this.remoteId = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       groupId = Value(groupId),
       organizerUid = Value(organizerUid),
       recipientName = Value(recipientName),
       startEpochDay = Value(startEpochDay),
       endEpochDay = Value(endEpochDay),
       daysNeededMask = Value(daysNeededMask),
       giftCardOk = Value(giftCardOk),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt),
       isDeleted = Value(isDeleted),
       pendingSync = Value(pendingSync);
  static Insertable<MealTrainEntity> custom({
    Expression<String>? id,
    Expression<String>? groupId,
    Expression<String>? organizerUid,
    Expression<String>? recipientName,
    Expression<String>? address,
    Expression<String>? dropoffWindow,
    Expression<int>? householdSize,
    Expression<String>? allergies,
    Expression<String>? notes,
    Expression<int>? startEpochDay,
    Expression<int>? endEpochDay,
    Expression<int>? daysNeededMask,
    Expression<bool>? giftCardOk,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<bool>? isDeleted,
    Expression<bool>? pendingSync,
    Expression<String>? remoteId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (groupId != null) 'groupId': groupId,
      if (organizerUid != null) 'organizerUid': organizerUid,
      if (recipientName != null) 'recipientName': recipientName,
      if (address != null) 'address': address,
      if (dropoffWindow != null) 'dropoffWindow': dropoffWindow,
      if (householdSize != null) 'householdSize': householdSize,
      if (allergies != null) 'allergies': allergies,
      if (notes != null) 'notes': notes,
      if (startEpochDay != null) 'startEpochDay': startEpochDay,
      if (endEpochDay != null) 'endEpochDay': endEpochDay,
      if (daysNeededMask != null) 'daysNeededMask': daysNeededMask,
      if (giftCardOk != null) 'giftCardOk': giftCardOk,
      if (createdAt != null) 'createdAt': createdAt,
      if (updatedAt != null) 'updatedAt': updatedAt,
      if (isDeleted != null) 'isDeleted': isDeleted,
      if (pendingSync != null) 'pendingSync': pendingSync,
      if (remoteId != null) 'remoteId': remoteId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MealTrainsCompanion copyWith({
    Value<String>? id,
    Value<String>? groupId,
    Value<String>? organizerUid,
    Value<String>? recipientName,
    Value<String?>? address,
    Value<String?>? dropoffWindow,
    Value<int?>? householdSize,
    Value<String?>? allergies,
    Value<String?>? notes,
    Value<int>? startEpochDay,
    Value<int>? endEpochDay,
    Value<int>? daysNeededMask,
    Value<bool>? giftCardOk,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<bool>? isDeleted,
    Value<bool>? pendingSync,
    Value<String?>? remoteId,
    Value<int>? rowid,
  }) {
    return MealTrainsCompanion(
      id: id ?? this.id,
      groupId: groupId ?? this.groupId,
      organizerUid: organizerUid ?? this.organizerUid,
      recipientName: recipientName ?? this.recipientName,
      address: address ?? this.address,
      dropoffWindow: dropoffWindow ?? this.dropoffWindow,
      householdSize: householdSize ?? this.householdSize,
      allergies: allergies ?? this.allergies,
      notes: notes ?? this.notes,
      startEpochDay: startEpochDay ?? this.startEpochDay,
      endEpochDay: endEpochDay ?? this.endEpochDay,
      daysNeededMask: daysNeededMask ?? this.daysNeededMask,
      giftCardOk: giftCardOk ?? this.giftCardOk,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      pendingSync: pendingSync ?? this.pendingSync,
      remoteId: remoteId ?? this.remoteId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (groupId.present) {
      map['groupId'] = Variable<String>(groupId.value);
    }
    if (organizerUid.present) {
      map['organizerUid'] = Variable<String>(organizerUid.value);
    }
    if (recipientName.present) {
      map['recipientName'] = Variable<String>(recipientName.value);
    }
    if (address.present) {
      map['address'] = Variable<String>(address.value);
    }
    if (dropoffWindow.present) {
      map['dropoffWindow'] = Variable<String>(dropoffWindow.value);
    }
    if (householdSize.present) {
      map['householdSize'] = Variable<int>(householdSize.value);
    }
    if (allergies.present) {
      map['allergies'] = Variable<String>(allergies.value);
    }
    if (notes.present) {
      map['notes'] = Variable<String>(notes.value);
    }
    if (startEpochDay.present) {
      map['startEpochDay'] = Variable<int>(startEpochDay.value);
    }
    if (endEpochDay.present) {
      map['endEpochDay'] = Variable<int>(endEpochDay.value);
    }
    if (daysNeededMask.present) {
      map['daysNeededMask'] = Variable<int>(daysNeededMask.value);
    }
    if (giftCardOk.present) {
      map['giftCardOk'] = Variable<bool>(giftCardOk.value);
    }
    if (createdAt.present) {
      map['createdAt'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updatedAt'] = Variable<int>(updatedAt.value);
    }
    if (isDeleted.present) {
      map['isDeleted'] = Variable<bool>(isDeleted.value);
    }
    if (pendingSync.present) {
      map['pendingSync'] = Variable<bool>(pendingSync.value);
    }
    if (remoteId.present) {
      map['remoteId'] = Variable<String>(remoteId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MealTrainsCompanion(')
          ..write('id: $id, ')
          ..write('groupId: $groupId, ')
          ..write('organizerUid: $organizerUid, ')
          ..write('recipientName: $recipientName, ')
          ..write('address: $address, ')
          ..write('dropoffWindow: $dropoffWindow, ')
          ..write('householdSize: $householdSize, ')
          ..write('allergies: $allergies, ')
          ..write('notes: $notes, ')
          ..write('startEpochDay: $startEpochDay, ')
          ..write('endEpochDay: $endEpochDay, ')
          ..write('daysNeededMask: $daysNeededMask, ')
          ..write('giftCardOk: $giftCardOk, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('isDeleted: $isDeleted, ')
          ..write('pendingSync: $pendingSync, ')
          ..write('remoteId: $remoteId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class MealTrainSlots extends Table
    with TableInfo<MealTrainSlots, MealTrainSlotEntity> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  MealTrainSlots(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _trainIdMeta = const VerificationMeta(
    'trainId',
  );
  late final GeneratedColumn<String> trainId = GeneratedColumn<String>(
    'trainId',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _epochDayMeta = const VerificationMeta(
    'epochDay',
  );
  late final GeneratedColumn<int> epochDay = GeneratedColumn<int>(
    'epochDay',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _volunteerUidMeta = const VerificationMeta(
    'volunteerUid',
  );
  late final GeneratedColumn<String> volunteerUid = GeneratedColumn<String>(
    'volunteerUid',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _volunteerNameMeta = const VerificationMeta(
    'volunteerName',
  );
  late final GeneratedColumn<String> volunteerName = GeneratedColumn<String>(
    'volunteerName',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _dishTitleMeta = const VerificationMeta(
    'dishTitle',
  );
  late final GeneratedColumn<String> dishTitle = GeneratedColumn<String>(
    'dishTitle',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _recipeIdMeta = const VerificationMeta(
    'recipeId',
  );
  late final GeneratedColumn<String> recipeId = GeneratedColumn<String>(
    'recipeId',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _takeoutMeta = const VerificationMeta(
    'takeout',
  );
  late final GeneratedColumn<bool> takeout = GeneratedColumn<bool>(
    'takeout',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updatedAt',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _isDeletedMeta = const VerificationMeta(
    'isDeleted',
  );
  late final GeneratedColumn<bool> isDeleted = GeneratedColumn<bool>(
    'isDeleted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _pendingSyncMeta = const VerificationMeta(
    'pendingSync',
  );
  late final GeneratedColumn<bool> pendingSync = GeneratedColumn<bool>(
    'pendingSync',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    trainId,
    epochDay,
    volunteerUid,
    volunteerName,
    dishTitle,
    recipeId,
    takeout,
    note,
    updatedAt,
    isDeleted,
    pendingSync,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'meal_train_slots';
  @override
  VerificationContext validateIntegrity(
    Insertable<MealTrainSlotEntity> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('trainId')) {
      context.handle(
        _trainIdMeta,
        trainId.isAcceptableOrUnknown(data['trainId']!, _trainIdMeta),
      );
    } else if (isInserting) {
      context.missing(_trainIdMeta);
    }
    if (data.containsKey('epochDay')) {
      context.handle(
        _epochDayMeta,
        epochDay.isAcceptableOrUnknown(data['epochDay']!, _epochDayMeta),
      );
    } else if (isInserting) {
      context.missing(_epochDayMeta);
    }
    if (data.containsKey('volunteerUid')) {
      context.handle(
        _volunteerUidMeta,
        volunteerUid.isAcceptableOrUnknown(
          data['volunteerUid']!,
          _volunteerUidMeta,
        ),
      );
    }
    if (data.containsKey('volunteerName')) {
      context.handle(
        _volunteerNameMeta,
        volunteerName.isAcceptableOrUnknown(
          data['volunteerName']!,
          _volunteerNameMeta,
        ),
      );
    }
    if (data.containsKey('dishTitle')) {
      context.handle(
        _dishTitleMeta,
        dishTitle.isAcceptableOrUnknown(data['dishTitle']!, _dishTitleMeta),
      );
    }
    if (data.containsKey('recipeId')) {
      context.handle(
        _recipeIdMeta,
        recipeId.isAcceptableOrUnknown(data['recipeId']!, _recipeIdMeta),
      );
    }
    if (data.containsKey('takeout')) {
      context.handle(
        _takeoutMeta,
        takeout.isAcceptableOrUnknown(data['takeout']!, _takeoutMeta),
      );
    } else if (isInserting) {
      context.missing(_takeoutMeta);
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    }
    if (data.containsKey('updatedAt')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updatedAt']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('isDeleted')) {
      context.handle(
        _isDeletedMeta,
        isDeleted.isAcceptableOrUnknown(data['isDeleted']!, _isDeletedMeta),
      );
    } else if (isInserting) {
      context.missing(_isDeletedMeta);
    }
    if (data.containsKey('pendingSync')) {
      context.handle(
        _pendingSyncMeta,
        pendingSync.isAcceptableOrUnknown(
          data['pendingSync']!,
          _pendingSyncMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_pendingSyncMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  MealTrainSlotEntity map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MealTrainSlotEntity(
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}trainId'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}epochDay'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}volunteerUid'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}volunteerName'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}dishTitle'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}recipeId'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}takeout'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      ),
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updatedAt'],
      )!,
      isDeleted: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}isDeleted'],
      )!,
      pendingSync: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}pendingSync'],
      )!,
    );
  }

  @override
  MealTrainSlots createAlias(String alias) {
    return MealTrainSlots(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const ['PRIMARY KEY(id)'];
  @override
  bool get dontWriteConstraints => true;
}

class MealTrainSlotsCompanion extends UpdateCompanion<MealTrainSlotEntity> {
  final Value<String> id;
  final Value<String> trainId;
  final Value<int> epochDay;
  final Value<String?> volunteerUid;
  final Value<String?> volunteerName;
  final Value<String?> dishTitle;
  final Value<String?> recipeId;
  final Value<bool> takeout;
  final Value<String?> note;
  final Value<int> updatedAt;
  final Value<bool> isDeleted;
  final Value<bool> pendingSync;
  final Value<int> rowid;
  const MealTrainSlotsCompanion({
    this.id = const Value.absent(),
    this.trainId = const Value.absent(),
    this.epochDay = const Value.absent(),
    this.volunteerUid = const Value.absent(),
    this.volunteerName = const Value.absent(),
    this.dishTitle = const Value.absent(),
    this.recipeId = const Value.absent(),
    this.takeout = const Value.absent(),
    this.note = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.isDeleted = const Value.absent(),
    this.pendingSync = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MealTrainSlotsCompanion.insert({
    required String id,
    required String trainId,
    required int epochDay,
    this.volunteerUid = const Value.absent(),
    this.volunteerName = const Value.absent(),
    this.dishTitle = const Value.absent(),
    this.recipeId = const Value.absent(),
    required bool takeout,
    this.note = const Value.absent(),
    required int updatedAt,
    required bool isDeleted,
    required bool pendingSync,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       trainId = Value(trainId),
       epochDay = Value(epochDay),
       takeout = Value(takeout),
       updatedAt = Value(updatedAt),
       isDeleted = Value(isDeleted),
       pendingSync = Value(pendingSync);
  static Insertable<MealTrainSlotEntity> custom({
    Expression<String>? id,
    Expression<String>? trainId,
    Expression<int>? epochDay,
    Expression<String>? volunteerUid,
    Expression<String>? volunteerName,
    Expression<String>? dishTitle,
    Expression<String>? recipeId,
    Expression<bool>? takeout,
    Expression<String>? note,
    Expression<int>? updatedAt,
    Expression<bool>? isDeleted,
    Expression<bool>? pendingSync,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (trainId != null) 'trainId': trainId,
      if (epochDay != null) 'epochDay': epochDay,
      if (volunteerUid != null) 'volunteerUid': volunteerUid,
      if (volunteerName != null) 'volunteerName': volunteerName,
      if (dishTitle != null) 'dishTitle': dishTitle,
      if (recipeId != null) 'recipeId': recipeId,
      if (takeout != null) 'takeout': takeout,
      if (note != null) 'note': note,
      if (updatedAt != null) 'updatedAt': updatedAt,
      if (isDeleted != null) 'isDeleted': isDeleted,
      if (pendingSync != null) 'pendingSync': pendingSync,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MealTrainSlotsCompanion copyWith({
    Value<String>? id,
    Value<String>? trainId,
    Value<int>? epochDay,
    Value<String?>? volunteerUid,
    Value<String?>? volunteerName,
    Value<String?>? dishTitle,
    Value<String?>? recipeId,
    Value<bool>? takeout,
    Value<String?>? note,
    Value<int>? updatedAt,
    Value<bool>? isDeleted,
    Value<bool>? pendingSync,
    Value<int>? rowid,
  }) {
    return MealTrainSlotsCompanion(
      id: id ?? this.id,
      trainId: trainId ?? this.trainId,
      epochDay: epochDay ?? this.epochDay,
      volunteerUid: volunteerUid ?? this.volunteerUid,
      volunteerName: volunteerName ?? this.volunteerName,
      dishTitle: dishTitle ?? this.dishTitle,
      recipeId: recipeId ?? this.recipeId,
      takeout: takeout ?? this.takeout,
      note: note ?? this.note,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      pendingSync: pendingSync ?? this.pendingSync,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (trainId.present) {
      map['trainId'] = Variable<String>(trainId.value);
    }
    if (epochDay.present) {
      map['epochDay'] = Variable<int>(epochDay.value);
    }
    if (volunteerUid.present) {
      map['volunteerUid'] = Variable<String>(volunteerUid.value);
    }
    if (volunteerName.present) {
      map['volunteerName'] = Variable<String>(volunteerName.value);
    }
    if (dishTitle.present) {
      map['dishTitle'] = Variable<String>(dishTitle.value);
    }
    if (recipeId.present) {
      map['recipeId'] = Variable<String>(recipeId.value);
    }
    if (takeout.present) {
      map['takeout'] = Variable<bool>(takeout.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (updatedAt.present) {
      map['updatedAt'] = Variable<int>(updatedAt.value);
    }
    if (isDeleted.present) {
      map['isDeleted'] = Variable<bool>(isDeleted.value);
    }
    if (pendingSync.present) {
      map['pendingSync'] = Variable<bool>(pendingSync.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MealTrainSlotsCompanion(')
          ..write('id: $id, ')
          ..write('trainId: $trainId, ')
          ..write('epochDay: $epochDay, ')
          ..write('volunteerUid: $volunteerUid, ')
          ..write('volunteerName: $volunteerName, ')
          ..write('dishTitle: $dishTitle, ')
          ..write('recipeId: $recipeId, ')
          ..write('takeout: $takeout, ')
          ..write('note: $note, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('isDeleted: $isDeleted, ')
          ..write('pendingSync: $pendingSync, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class SyncOutbox extends Table with TableInfo<SyncOutbox, SyncOutboxEntity> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  SyncOutbox(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'PRIMARY KEY AUTOINCREMENT NOT NULL',
  );
  static const VerificationMeta _collectionMeta = const VerificationMeta(
    'collection',
  );
  late final GeneratedColumn<String> collection = GeneratedColumn<String>(
    'collection',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _docIdMeta = const VerificationMeta('docId');
  late final GeneratedColumn<String> docId = GeneratedColumn<String>(
    'docId',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _fieldsJsonMeta = const VerificationMeta(
    'fieldsJson',
  );
  late final GeneratedColumn<String> fieldsJson = GeneratedColumn<String>(
    'fieldsJson',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'createdAt',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _attemptsMeta = const VerificationMeta(
    'attempts',
  );
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _writerUidMeta = const VerificationMeta(
    'writerUid',
  );
  late final GeneratedColumn<String> writerUid = GeneratedColumn<String>(
    'writerUid',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints: '',
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    collection,
    docId,
    fieldsJson,
    createdAt,
    attempts,
    writerUid,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_outbox';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncOutboxEntity> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('collection')) {
      context.handle(
        _collectionMeta,
        collection.isAcceptableOrUnknown(data['collection']!, _collectionMeta),
      );
    } else if (isInserting) {
      context.missing(_collectionMeta);
    }
    if (data.containsKey('docId')) {
      context.handle(
        _docIdMeta,
        docId.isAcceptableOrUnknown(data['docId']!, _docIdMeta),
      );
    } else if (isInserting) {
      context.missing(_docIdMeta);
    }
    if (data.containsKey('fieldsJson')) {
      context.handle(
        _fieldsJsonMeta,
        fieldsJson.isAcceptableOrUnknown(data['fieldsJson']!, _fieldsJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_fieldsJsonMeta);
    }
    if (data.containsKey('createdAt')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['createdAt']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('attempts')) {
      context.handle(
        _attemptsMeta,
        attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta),
      );
    } else if (isInserting) {
      context.missing(_attemptsMeta);
    }
    if (data.containsKey('writerUid')) {
      context.handle(
        _writerUidMeta,
        writerUid.isAcceptableOrUnknown(data['writerUid']!, _writerUidMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SyncOutboxEntity map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncOutboxEntity(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      collection: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}collection'],
      )!,
      docId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}docId'],
      )!,
      fieldsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}fieldsJson'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}createdAt'],
      )!,
      attempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempts'],
      )!,
      writerUid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}writerUid'],
      ),
    );
  }

  @override
  SyncOutbox createAlias(String alias) {
    return SyncOutbox(attachedDatabase, alias);
  }

  @override
  bool get dontWriteConstraints => true;
}

class SyncOutboxCompanion extends UpdateCompanion<SyncOutboxEntity> {
  final Value<int> id;
  final Value<String> collection;
  final Value<String> docId;
  final Value<String> fieldsJson;
  final Value<int> createdAt;
  final Value<int> attempts;
  final Value<String?> writerUid;
  const SyncOutboxCompanion({
    this.id = const Value.absent(),
    this.collection = const Value.absent(),
    this.docId = const Value.absent(),
    this.fieldsJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.attempts = const Value.absent(),
    this.writerUid = const Value.absent(),
  });
  SyncOutboxCompanion.insert({
    this.id = const Value.absent(),
    required String collection,
    required String docId,
    required String fieldsJson,
    required int createdAt,
    required int attempts,
    this.writerUid = const Value.absent(),
  }) : collection = Value(collection),
       docId = Value(docId),
       fieldsJson = Value(fieldsJson),
       createdAt = Value(createdAt),
       attempts = Value(attempts);
  static Insertable<SyncOutboxEntity> custom({
    Expression<int>? id,
    Expression<String>? collection,
    Expression<String>? docId,
    Expression<String>? fieldsJson,
    Expression<int>? createdAt,
    Expression<int>? attempts,
    Expression<String>? writerUid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (collection != null) 'collection': collection,
      if (docId != null) 'docId': docId,
      if (fieldsJson != null) 'fieldsJson': fieldsJson,
      if (createdAt != null) 'createdAt': createdAt,
      if (attempts != null) 'attempts': attempts,
      if (writerUid != null) 'writerUid': writerUid,
    });
  }

  SyncOutboxCompanion copyWith({
    Value<int>? id,
    Value<String>? collection,
    Value<String>? docId,
    Value<String>? fieldsJson,
    Value<int>? createdAt,
    Value<int>? attempts,
    Value<String?>? writerUid,
  }) {
    return SyncOutboxCompanion(
      id: id ?? this.id,
      collection: collection ?? this.collection,
      docId: docId ?? this.docId,
      fieldsJson: fieldsJson ?? this.fieldsJson,
      createdAt: createdAt ?? this.createdAt,
      attempts: attempts ?? this.attempts,
      writerUid: writerUid ?? this.writerUid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (collection.present) {
      map['collection'] = Variable<String>(collection.value);
    }
    if (docId.present) {
      map['docId'] = Variable<String>(docId.value);
    }
    if (fieldsJson.present) {
      map['fieldsJson'] = Variable<String>(fieldsJson.value);
    }
    if (createdAt.present) {
      map['createdAt'] = Variable<int>(createdAt.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (writerUid.present) {
      map['writerUid'] = Variable<String>(writerUid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncOutboxCompanion(')
          ..write('id: $id, ')
          ..write('collection: $collection, ')
          ..write('docId: $docId, ')
          ..write('fieldsJson: $fieldsJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('attempts: $attempts, ')
          ..write('writerUid: $writerUid')
          ..write(')'))
        .toString();
  }
}

class SyncOwned extends Table with TableInfo<SyncOwned, SyncOwnedEntity> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  SyncOwned(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _tableName$Meta = const VerificationMeta(
    'tableName\$',
  );
  late final GeneratedColumn<String> tableName$ = GeneratedColumn<String>(
    'tableName',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _docIdMeta = const VerificationMeta('docId');
  late final GeneratedColumn<String> docId = GeneratedColumn<String>(
    'docId',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _uidMeta = const VerificationMeta('uid');
  late final GeneratedColumn<String> uid = GeneratedColumn<String>(
    'uid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [tableName$, docId, uid];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_owned';
  @override
  VerificationContext validateIntegrity(
    Insertable<SyncOwnedEntity> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('tableName')) {
      context.handle(
        _tableName$Meta,
        tableName$.isAcceptableOrUnknown(data['tableName']!, _tableName$Meta),
      );
    } else if (isInserting) {
      context.missing(_tableName$Meta);
    }
    if (data.containsKey('docId')) {
      context.handle(
        _docIdMeta,
        docId.isAcceptableOrUnknown(data['docId']!, _docIdMeta),
      );
    } else if (isInserting) {
      context.missing(_docIdMeta);
    }
    if (data.containsKey('uid')) {
      context.handle(
        _uidMeta,
        uid.isAcceptableOrUnknown(data['uid']!, _uidMeta),
      );
    } else if (isInserting) {
      context.missing(_uidMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {tableName$, docId};
  @override
  SyncOwnedEntity map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncOwnedEntity.fromRow(
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}tableName'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}docId'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uid'],
      )!,
    );
  }

  @override
  SyncOwned createAlias(String alias) {
    return SyncOwned(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const ['PRIMARY KEY(tableName, docId)'];
  @override
  bool get dontWriteConstraints => true;
}

class SyncOwnedCompanion extends UpdateCompanion<SyncOwnedEntity> {
  final Value<String> tableName$;
  final Value<String> docId;
  final Value<String> uid;
  final Value<int> rowid;
  const SyncOwnedCompanion({
    this.tableName$ = const Value.absent(),
    this.docId = const Value.absent(),
    this.uid = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncOwnedCompanion.insert({
    required String tableName$,
    required String docId,
    required String uid,
    this.rowid = const Value.absent(),
  }) : tableName$ = Value(tableName$),
       docId = Value(docId),
       uid = Value(uid);
  static Insertable<SyncOwnedEntity> custom({
    Expression<String>? tableName$,
    Expression<String>? docId,
    Expression<String>? uid,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (tableName$ != null) 'tableName': tableName$,
      if (docId != null) 'docId': docId,
      if (uid != null) 'uid': uid,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncOwnedCompanion copyWith({
    Value<String>? tableName$,
    Value<String>? docId,
    Value<String>? uid,
    Value<int>? rowid,
  }) {
    return SyncOwnedCompanion(
      tableName$: tableName$ ?? this.tableName$,
      docId: docId ?? this.docId,
      uid: uid ?? this.uid,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (tableName$.present) {
      map['tableName'] = Variable<String>(tableName$.value);
    }
    if (docId.present) {
      map['docId'] = Variable<String>(docId.value);
    }
    if (uid.present) {
      map['uid'] = Variable<String>(uid.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncOwnedCompanion(')
          ..write('tableName\$: ${tableName$}, ')
          ..write('docId: $docId, ')
          ..write('uid: $uid, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class PhotoNotes extends Table with TableInfo<PhotoNotes, PhotoNoteEntity> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  PhotoNotes(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _uidMeta = const VerificationMeta('uid');
  late final GeneratedColumn<String> uid = GeneratedColumn<String>(
    'uid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  static const VerificationMeta _atMeta = const VerificationMeta('at');
  late final GeneratedColumn<int> at = GeneratedColumn<int>(
    'at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL',
  );
  @override
  List<GeneratedColumn> get $columns => [key, uid, kind, at];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'photo_notes';
  @override
  VerificationContext validateIntegrity(
    Insertable<PhotoNoteEntity> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('uid')) {
      context.handle(
        _uidMeta,
        uid.isAcceptableOrUnknown(data['uid']!, _uidMeta),
      );
    } else if (isInserting) {
      context.missing(_uidMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('at')) {
      context.handle(_atMeta, at.isAcceptableOrUnknown(data['at']!, _atMeta));
    } else if (isInserting) {
      context.missing(_atMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  PhotoNoteEntity map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PhotoNoteEntity(
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uid'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}at'],
      )!,
    );
  }

  @override
  PhotoNotes createAlias(String alias) {
    return PhotoNotes(attachedDatabase, alias);
  }

  @override
  List<String> get customConstraints => const ['PRIMARY KEY("key")'];
  @override
  bool get dontWriteConstraints => true;
}

class PhotoNotesCompanion extends UpdateCompanion<PhotoNoteEntity> {
  final Value<String> key;
  final Value<String> uid;
  final Value<String> kind;
  final Value<int> at;
  final Value<int> rowid;
  const PhotoNotesCompanion({
    this.key = const Value.absent(),
    this.uid = const Value.absent(),
    this.kind = const Value.absent(),
    this.at = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PhotoNotesCompanion.insert({
    required String key,
    required String uid,
    required String kind,
    required int at,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       uid = Value(uid),
       kind = Value(kind),
       at = Value(at);
  static Insertable<PhotoNoteEntity> custom({
    Expression<String>? key,
    Expression<String>? uid,
    Expression<String>? kind,
    Expression<int>? at,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (uid != null) 'uid': uid,
      if (kind != null) 'kind': kind,
      if (at != null) 'at': at,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PhotoNotesCompanion copyWith({
    Value<String>? key,
    Value<String>? uid,
    Value<String>? kind,
    Value<int>? at,
    Value<int>? rowid,
  }) {
    return PhotoNotesCompanion(
      key: key ?? this.key,
      uid: uid ?? this.uid,
      kind: kind ?? this.kind,
      at: at ?? this.at,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (uid.present) {
      map['uid'] = Variable<String>(uid.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (at.present) {
      map['at'] = Variable<int>(at.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PhotoNotesCompanion(')
          ..write('key: $key, ')
          ..write('uid: $uid, ')
          ..write('kind: $kind, ')
          ..write('at: $at, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$RecipeDatabase extends GeneratedDatabase {
  _$RecipeDatabase(QueryExecutor e) : super(e);
  $RecipeDatabaseManager get managers => $RecipeDatabaseManager(this);
  late final Recipes recipes = Recipes(this);
  late final Pantry pantry = Pantry(this);
  late final Plan plan = Plan(this);
  late final Grocery grocery = Grocery(this);
  late final CookLog cookLog = CookLog(this);
  late final MealTrains mealTrains = MealTrains(this);
  late final MealTrainSlots mealTrainSlots = MealTrainSlots(this);
  late final SyncOutbox syncOutbox = SyncOutbox(this);
  late final SyncOwned syncOwned = SyncOwned(this);
  late final PhotoNotes photoNotes = PhotoNotes(this);
  Selectable<PhotoNoteEntity> photoNotesOf(String uid) {
    return customSelect(
      'SELECT * FROM photo_notes WHERE uid = ?1',
      variables: [Variable<String>(uid)],
      readsFrom: {this.photoNotes},
    ).asyncMap(this.photoNotes.mapFromRow);
  }

  Future<int> photoNotesRemove(String key) {
    return customUpdate(
      'DELETE FROM photo_notes WHERE "key" = ?1',
      variables: [Variable<String>(key)],
      updates: {this.photoNotes},
      updateKind: UpdateKind.delete,
    );
  }

  Selectable<RecipeEntity> recipesObserveBox(String boxId) {
    return customSelect(
      'SELECT * FROM recipes WHERE isDeleted = 0 AND boxId = ?1 ORDER BY updatedAt DESC',
      variables: [Variable<String>(boxId)],
      readsFrom: {this.recipes},
    ).asyncMap(this.recipes.mapFromRow);
  }

  Selectable<RecipeEntity> recipesAll() {
    return customSelect(
      'SELECT * FROM recipes WHERE isDeleted = 0 ORDER BY updatedAt DESC',
      variables: [],
      readsFrom: {this.recipes},
    ).asyncMap(this.recipes.mapFromRow);
  }

  Selectable<RecipeEntity> recipesGet(String id) {
    return customSelect(
      'SELECT * FROM recipes WHERE id = ?1 AND isDeleted = 0',
      variables: [Variable<String>(id)],
      readsFrom: {this.recipes},
    ).asyncMap(this.recipes.mapFromRow);
  }

  Selectable<int> recipesCount() {
    return customSelect(
      'SELECT COUNT(*) AS _c0 FROM recipes WHERE isDeleted = 0',
      variables: [],
      readsFrom: {this.recipes},
    ).map((QueryRow row) => row.read<int>('_c0'));
  }

  Future<int> recipesSetJson(String json, String id) {
    return customUpdate(
      'UPDATE recipes SET json = ?1 WHERE id = ?2',
      variables: [Variable<String>(json), Variable<String>(id)],
      updates: {this.recipes},
      updateKind: UpdateKind.update,
    );
  }

  Future<int> recipesSoftDelete(int now, String id) {
    return customUpdate(
      'UPDATE recipes SET isDeleted = 1, pendingSync = 1, updatedAt = ?1 WHERE id = ?2',
      variables: [Variable<int>(now), Variable<String>(id)],
      updates: {this.recipes},
      updateKind: UpdateKind.update,
    );
  }

  Selectable<String> recipesDeletedWithPhotoRef() {
    return customSelect(
      'SELECT json FROM recipes WHERE isDeleted = 1 AND json LIKE \'%"photoRef":"%\'',
      variables: [],
      readsFrom: {this.recipes},
    ).map((QueryRow row) => row.read<String>('json'));
  }

  Selectable<String> recipesDeletedIds() {
    return customSelect(
      'SELECT id FROM recipes WHERE isDeleted = 1',
      variables: [],
      readsFrom: {this.recipes},
    ).map((QueryRow row) => row.read<String>('id'));
  }

  Selectable<PantryEntity> pantryObserve() {
    return customSelect(
      'SELECT * FROM pantry WHERE isDeleted = 0 ORDER BY category, name COLLATE NOCASE',
      variables: [],
      readsFrom: {this.pantry},
    ).asyncMap(this.pantry.mapFromRow);
  }

  Selectable<PantryEntity> pantryAll() {
    return customSelect(
      'SELECT * FROM pantry WHERE isDeleted = 0',
      variables: [],
      readsFrom: {this.pantry},
    ).asyncMap(this.pantry.mapFromRow);
  }

  Future<int> pantrySoftDelete(int now, String id) {
    return customUpdate(
      'UPDATE pantry SET isDeleted = 1, pendingSync = 1, updatedAt = ?1 WHERE id = ?2',
      variables: [Variable<int>(now), Variable<String>(id)],
      updates: {this.pantry},
      updateKind: UpdateKind.update,
    );
  }

  Selectable<PlanEntity> planRange(int from, int to) {
    return customSelect(
      'SELECT * FROM "plan" WHERE isDeleted = 0 AND epochDay BETWEEN ?1 AND ?2 ORDER BY epochDay, updatedAt',
      variables: [Variable<int>(from), Variable<int>(to)],
      readsFrom: {this.plan},
    ).asyncMap(this.plan.mapFromRow);
  }

  Future<int> planSoftDelete(int now, String id) {
    return customUpdate(
      'UPDATE "plan" SET isDeleted = 1, pendingSync = 1, updatedAt = ?1 WHERE id = ?2',
      variables: [Variable<int>(now), Variable<String>(id)],
      updates: {this.plan},
      updateKind: UpdateKind.update,
    );
  }

  Selectable<GroceryEntity> groceryAll() {
    return customSelect(
      'SELECT * FROM grocery WHERE isDeleted = 0 ORDER BY checked, sortOrder',
      variables: [],
      readsFrom: {this.grocery},
    ).asyncMap(this.grocery.mapFromRow);
  }

  Future<int> grocerySoftDelete(int now, List<String> ids) {
    var $arrayStartIndex = 2;
    final expandedids = $expandVar($arrayStartIndex, ids.length);
    $arrayStartIndex += ids.length;
    return customUpdate(
      'UPDATE grocery SET isDeleted = 1, pendingSync = 1, updatedAt = ?1 WHERE id IN ($expandedids)',
      variables: [Variable<int>(now), for (var $ in ids) Variable<String>($)],
      updates: {this.grocery},
      updateKind: UpdateKind.update,
    );
  }

  Selectable<CookLogLastCookedResult> cookLogLastCooked() {
    return customSelect(
      'SELECT recipeId, MAX(cookedAt) AS cookedAt FROM cook_log GROUP BY recipeId',
      variables: [],
      readsFrom: {this.cookLog},
    ).map(
      (QueryRow row) => CookLogLastCookedResult(
        recipeId: row.read<String>('recipeId'),
        cookedAt: row.readNullable<int>('cookedAt'),
      ),
    );
  }

  Selectable<CookLogEntity> cookLogObserveFor(String recipeId) {
    return customSelect(
      'SELECT * FROM cook_log WHERE recipeId = ?1 ORDER BY cookedAt DESC',
      variables: [Variable<String>(recipeId)],
      readsFrom: {this.cookLog},
    ).asyncMap(this.cookLog.mapFromRow);
  }

  Selectable<CookLogEntity> cookLogWithPhotos() {
    return customSelect(
      'SELECT * FROM cook_log WHERE photo IS NOT NULL OR photoRef IS NOT NULL',
      variables: [],
      readsFrom: {this.cookLog},
    ).asyncMap(this.cookLog.mapFromRow);
  }

  Selectable<CookLogEntity> cookLogGet(String id) {
    return customSelect(
      'SELECT * FROM cook_log WHERE id = ?1',
      variables: [Variable<String>(id)],
      readsFrom: {this.cookLog},
    ).asyncMap(this.cookLog.mapFromRow);
  }

  Selectable<CookLogEntity> cookLogOf(String recipeId, List<String> ids) {
    var $arrayStartIndex = 2;
    final expandedids = $expandVar($arrayStartIndex, ids.length);
    $arrayStartIndex += ids.length;
    return customSelect(
      'SELECT * FROM cook_log WHERE recipeId = ?1 AND id IN ($expandedids)',
      variables: [
        Variable<String>(recipeId),
        for (var $ in ids) Variable<String>($),
      ],
      readsFrom: {this.cookLog},
    ).asyncMap(this.cookLog.mapFromRow);
  }

  Future<int> cookLogDropRefWithPhoto(String id, String? ref) {
    return customUpdate(
      'UPDATE cook_log SET photoRef = NULL WHERE id = ?1 AND photoRef = ?2 AND photo IS NOT NULL',
      variables: [Variable<String>(id), Variable<String>(ref)],
      updates: {this.cookLog},
      updateKind: UpdateKind.update,
    );
  }

  Selectable<String> cookLogIds() {
    return customSelect(
      'SELECT id FROM cook_log',
      variables: [],
      readsFrom: {this.cookLog},
    ).map((QueryRow row) => row.read<String>('id'));
  }

  Future<int> cookLogSetPhotoRef(String? ref, String id) {
    return customUpdate(
      'UPDATE cook_log SET photoRef = ?1 WHERE id = ?2',
      variables: [Variable<String>(ref), Variable<String>(id)],
      updates: {this.cookLog},
      updateKind: UpdateKind.update,
    );
  }

  Selectable<String> cookLogIdsFor(String recipeId) {
    return customSelect(
      'SELECT id FROM cook_log WHERE recipeId = ?1',
      variables: [Variable<String>(recipeId)],
      readsFrom: {this.cookLog},
    ).map((QueryRow row) => row.read<String>('id'));
  }

  Future<int> cookLogMove(String to, String from, List<String> ids) {
    var $arrayStartIndex = 3;
    final expandedids = $expandVar($arrayStartIndex, ids.length);
    $arrayStartIndex += ids.length;
    return customUpdate(
      'UPDATE cook_log SET recipeId = ?1 WHERE recipeId = ?2 AND id IN ($expandedids)',
      variables: [
        Variable<String>(to),
        Variable<String>(from),
        for (var $ in ids) Variable<String>($),
      ],
      updates: {this.cookLog},
      updateKind: UpdateKind.update,
    );
  }

  Selectable<MealTrainEntity> mealTrainsObserveAll() {
    return customSelect(
      'SELECT * FROM meal_trains WHERE isDeleted = 0 ORDER BY startEpochDay DESC',
      variables: [],
      readsFrom: {this.mealTrains},
    ).asyncMap(this.mealTrains.mapFromRow);
  }

  Selectable<MealTrainEntity> mealTrainsObserveForGroup(String groupId) {
    return customSelect(
      'SELECT * FROM meal_trains WHERE isDeleted = 0 AND groupId = ?1 ORDER BY startEpochDay DESC',
      variables: [Variable<String>(groupId)],
      readsFrom: {this.mealTrains},
    ).asyncMap(this.mealTrains.mapFromRow);
  }

  Selectable<MealTrainEntity> mealTrainsGet(String id) {
    return customSelect(
      'SELECT * FROM meal_trains WHERE id = ?1 AND isDeleted = 0',
      variables: [Variable<String>(id)],
      readsFrom: {this.mealTrains},
    ).asyncMap(this.mealTrains.mapFromRow);
  }

  Future<int> mealTrainsSoftDelete(int now, String id) {
    return customUpdate(
      'UPDATE meal_trains SET isDeleted = 1, pendingSync = 1, updatedAt = ?1 WHERE id = ?2',
      variables: [Variable<int>(now), Variable<String>(id)],
      updates: {this.mealTrains},
      updateKind: UpdateKind.update,
    );
  }

  Selectable<MealTrainSlotEntity> mealTrainsSlots(String trainId) {
    return customSelect(
      'SELECT * FROM meal_train_slots WHERE isDeleted = 0 AND trainId = ?1 ORDER BY epochDay',
      variables: [Variable<String>(trainId)],
      readsFrom: {this.mealTrainSlots},
    ).asyncMap(this.mealTrainSlots.mapFromRow);
  }

  Future<int> mealTrainsSoftDeleteSlot(int now, String id) {
    return customUpdate(
      'UPDATE meal_train_slots SET isDeleted = 1, pendingSync = 1, updatedAt = ?1 WHERE id = ?2',
      variables: [Variable<int>(now), Variable<String>(id)],
      updates: {this.mealTrainSlots},
      updateKind: UpdateKind.update,
    );
  }

  Selectable<MealTrainEntity> mealTrainsPendingTrains() {
    return customSelect(
      'SELECT * FROM meal_trains WHERE pendingSync = 1',
      variables: [],
      readsFrom: {this.mealTrains},
    ).asyncMap(this.mealTrains.mapFromRow);
  }

  Selectable<MealTrainEntity> mealTrainsGetIncludingDeleted(String id) {
    return customSelect(
      'SELECT * FROM meal_trains WHERE id = ?1',
      variables: [Variable<String>(id)],
      readsFrom: {this.mealTrains},
    ).asyncMap(this.mealTrains.mapFromRow);
  }

  Selectable<MealTrainSlotEntity> mealTrainsPendingSlots() {
    return customSelect(
      'SELECT * FROM meal_train_slots WHERE pendingSync = 1',
      variables: [],
      readsFrom: {this.mealTrainSlots},
    ).asyncMap(this.mealTrainSlots.mapFromRow);
  }

  Future<int> mealTrainsMarkTrainSynced(String id, int upTo) {
    return customUpdate(
      'UPDATE meal_trains SET pendingSync = 0 WHERE id = ?1 AND updatedAt <= ?2',
      variables: [Variable<String>(id), Variable<int>(upTo)],
      updates: {this.mealTrains},
      updateKind: UpdateKind.update,
    );
  }

  Future<int> mealTrainsMarkSlotSynced(String id, int upTo) {
    return customUpdate(
      'UPDATE meal_train_slots SET pendingSync = 0 WHERE id = ?1 AND updatedAt <= ?2',
      variables: [Variable<String>(id), Variable<int>(upTo)],
      updates: {this.mealTrainSlots},
      updateKind: UpdateKind.update,
    );
  }

  Selectable<SyncOutboxEntity> outboxNext(int limit) {
    return customSelect(
      'SELECT * FROM sync_outbox ORDER BY id LIMIT ?1',
      variables: [Variable<int>(limit)],
      readsFrom: {this.syncOutbox},
    ).asyncMap(this.syncOutbox.mapFromRow);
  }

  Selectable<int> outboxCount() {
    return customSelect(
      'SELECT COUNT(*) AS _c0 FROM sync_outbox',
      variables: [],
      readsFrom: {this.syncOutbox},
    ).map((QueryRow row) => row.read<int>('_c0'));
  }

  Future<int> outboxDelete(List<int> ids) {
    var $arrayStartIndex = 1;
    final expandedids = $expandVar($arrayStartIndex, ids.length);
    $arrayStartIndex += ids.length;
    return customUpdate(
      'DELETE FROM sync_outbox WHERE id IN ($expandedids)',
      variables: [for (var $ in ids) Variable<int>($)],
      updates: {this.syncOutbox},
      updateKind: UpdateKind.delete,
    );
  }

  Future<int> outboxMarkAttempt(int id) {
    return customUpdate(
      'UPDATE sync_outbox SET attempts = attempts + 1 WHERE id = ?1',
      variables: [Variable<int>(id)],
      updates: {this.syncOutbox},
      updateKind: UpdateKind.update,
    );
  }

  Future<int> outboxClear() {
    return customUpdate(
      'DELETE FROM sync_outbox',
      variables: [],
      updates: {this.syncOutbox},
      updateKind: UpdateKind.delete,
    );
  }

  Selectable<int> outboxCountFor(String uid) {
    return customSelect(
      'SELECT COUNT(*) AS _c0 FROM sync_outbox WHERE substr(collection, 1, length(?1) + 7) = \'users/\' || ?1 || \'/\' OR(substr(collection, 1, 6) != \'users/\' AND(writerUid IS NULL OR writerUid = ?1))',
      variables: [Variable<String>(uid)],
      readsFrom: {this.syncOutbox},
    ).map((QueryRow row) => row.read<int>('_c0'));
  }

  Selectable<SyncOutboxEntity> outboxNextAfter(int afterId, int limit) {
    return customSelect(
      'SELECT * FROM sync_outbox WHERE id > ?1 ORDER BY id LIMIT ?2',
      variables: [Variable<int>(afterId), Variable<int>(limit)],
      readsFrom: {this.syncOutbox},
    ).asyncMap(this.syncOutbox.mapFromRow);
  }

  Future<int> outboxTagUntagged(String? uid) {
    return customUpdate(
      'UPDATE sync_outbox SET writerUid = ?1 WHERE writerUid IS NULL AND substr(collection, 1, 6) != \'users/\'',
      variables: [Variable<String>(uid)],
      updates: {this.syncOutbox},
      updateKind: UpdateKind.update,
    );
  }

  Future<int> outboxDeleteUserPathsExcept(String uid) {
    return customUpdate(
      'DELETE FROM sync_outbox WHERE substr(collection, 1, 6) = \'users/\' AND substr(collection, 1, length(?1) + 7) != \'users/\' || ?1 || \'/\'',
      variables: [Variable<String>(uid)],
      updates: {this.syncOutbox},
      updateKind: UpdateKind.delete,
    );
  }

  Selectable<int> outboxCountForDoc(String collection, String docId) {
    return customSelect(
      'SELECT COUNT(*) AS _c0 FROM sync_outbox WHERE collection = ?1 AND docId = ?2',
      variables: [Variable<String>(collection), Variable<String>(docId)],
      readsFrom: {this.syncOutbox},
    ).map((QueryRow row) => row.read<int>('_c0'));
  }

  Selectable<String> outboxDocIds(String collection) {
    return customSelect(
      'SELECT DISTINCT docId FROM sync_outbox WHERE collection = ?1',
      variables: [Variable<String>(collection)],
      readsFrom: {this.syncOutbox},
    ).map((QueryRow row) => row.read<String>('docId'));
  }

  Selectable<String> outboxOwnedByOthers(String table, String uid) {
    return customSelect(
      'SELECT docId FROM sync_owned WHERE tableName = ?1 AND uid != ?2',
      variables: [Variable<String>(table), Variable<String>(uid)],
      readsFrom: {this.syncOwned},
    ).map((QueryRow row) => row.read<String>('docId'));
  }

  Selectable<SyncOwnedEntity> outboxOthersRows(String table, String uid) {
    return customSelect(
      'SELECT * FROM sync_owned WHERE tableName = ?1 AND uid != ?2',
      variables: [Variable<String>(table), Variable<String>(uid)],
      readsFrom: {this.syncOwned},
    ).asyncMap(this.syncOwned.mapFromRow);
  }

  Selectable<OutboxOthersQueuedResult> outboxOthersQueued(String uid) {
    return customSelect(
      'SELECT DISTINCT collection, docId FROM sync_outbox WHERE substr(collection, 1, 6) = \'users/\' AND substr(collection, 1, length(?1) + 7) != \'users/\' || ?1 || \'/\'',
      variables: [Variable<String>(uid)],
      readsFrom: {this.syncOutbox},
    ).map(
      (QueryRow row) => OutboxOthersQueuedResult(
        collection: row.read<String>('collection'),
        docId: row.read<String>('docId'),
      ),
    );
  }

  Selectable<int> outboxIsOwned(String table, String docId) {
    return customSelect(
      'SELECT COUNT(*) AS _c0 FROM sync_owned WHERE tableName = ?1 AND docId = ?2',
      variables: [Variable<String>(table), Variable<String>(docId)],
      readsFrom: {this.syncOwned},
    ).map((QueryRow row) => row.read<int>('_c0'));
  }

  Future<int> outboxForgetNeverSent(String uid) {
    return customUpdate(
      'DELETE FROM sync_owned WHERE uid = ?1 AND substr(tableName, -1) = \'!\'',
      variables: [Variable<String>(uid)],
      updates: {this.syncOwned},
      updateKind: UpdateKind.delete,
    );
  }

  Future<int> outboxLeaveCooksToOthers(String uid) {
    return customUpdate(
      'UPDATE cook_log SET ownerUid = (SELECT o.uid FROM sync_owned AS o WHERE o.docId = cook_log.recipeId AND o.tableName IN (\'recipes\', \'recipes!\') AND o.uid != ?1 LIMIT 1) WHERE ownerUid IS NULL AND recipeId IN (SELECT docId FROM sync_owned WHERE tableName IN (\'recipes\', \'recipes!\') AND uid != ?1)',
      variables: [Variable<String>(uid)],
      updates: {this.cookLog},
      updateKind: UpdateKind.update,
    );
  }

  Future<int> outboxClaimCooks(String? uid) {
    return customUpdate(
      'UPDATE cook_log SET ownerUid = ?1 WHERE ownerUid IS NULL AND recipeId IN (SELECT id FROM recipes)',
      variables: [Variable<String>(uid)],
      updates: {this.cookLog},
      updateKind: UpdateKind.update,
    );
  }

  Future<int> outboxForgetOwnersExcept(String uid) {
    return customUpdate(
      'DELETE FROM sync_owned WHERE uid != ?1 AND substr(tableName, -1) != \'!\'',
      variables: [Variable<String>(uid)],
      updates: {this.syncOwned},
      updateKind: UpdateKind.delete,
    );
  }

  Future<int> outboxDeleteRecipesOwnedByOthers(String uid) {
    return customUpdate(
      'DELETE FROM recipes WHERE id IN (SELECT docId FROM sync_owned WHERE tableName = \'recipes\' AND uid != ?1)',
      variables: [Variable<String>(uid)],
      updates: {this.recipes},
      updateKind: UpdateKind.delete,
    );
  }

  Future<int> outboxDeletePantryOwnedByOthers(String uid) {
    return customUpdate(
      'DELETE FROM pantry WHERE id IN (SELECT docId FROM sync_owned WHERE tableName = \'pantry\' AND uid != ?1)',
      variables: [Variable<String>(uid)],
      updates: {this.pantry},
      updateKind: UpdateKind.delete,
    );
  }

  Future<int> outboxDeletePlanOwnedByOthers(String uid) {
    return customUpdate(
      'DELETE FROM "plan" WHERE id IN (SELECT docId FROM sync_owned WHERE tableName = \'plan\' AND uid != ?1)',
      variables: [Variable<String>(uid)],
      updates: {this.plan},
      updateKind: UpdateKind.delete,
    );
  }

  Future<int> outboxDeleteGroceryOwnedByOthers(String uid) {
    return customUpdate(
      'DELETE FROM grocery WHERE id IN (SELECT docId FROM sync_owned WHERE tableName = \'grocery\' AND uid != ?1)',
      variables: [Variable<String>(uid)],
      updates: {this.grocery},
      updateKind: UpdateKind.delete,
    );
  }

  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    recipes,
    pantry,
    plan,
    grocery,
    cookLog,
    mealTrains,
    mealTrainSlots,
    syncOutbox,
    syncOwned,
    photoNotes,
  ];
}

typedef $RecipesCreateCompanionBuilder = RecipesCompanion Function({
  required String id,
  required String boxId,
  required String title,
  required String searchText,
  required bool favorite,
  required String json,
  required int createdAt,
  required int updatedAt,
  required bool isDeleted,
  required bool pendingSync,
  Value<String?> remoteId,
  Value<int> rowid,
});
typedef $RecipesUpdateCompanionBuilder = RecipesCompanion Function({
  Value<String> id,
  Value<String> boxId,
  Value<String> title,
  Value<String> searchText,
  Value<bool> favorite,
  Value<String> json,
  Value<int> createdAt,
  Value<int> updatedAt,
  Value<bool> isDeleted,
  Value<bool> pendingSync,
  Value<String?> remoteId,
  Value<int> rowid,
});

class $RecipesFilterComposer extends Composer<_$RecipeDatabase, Recipes> {
  $RecipesFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get boxId => $composableBuilder(
    column: $table.boxId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get searchText => $composableBuilder(
    column: $table.searchText,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get favorite => $composableBuilder(
    column: $table.favorite,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get remoteId => $composableBuilder(
    column: $table.remoteId,
    builder: (column) => ColumnFilters(column),
  );
}

class $RecipesOrderingComposer extends Composer<_$RecipeDatabase, Recipes> {
  $RecipesOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get boxId => $composableBuilder(
    column: $table.boxId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get searchText => $composableBuilder(
    column: $table.searchText,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get favorite => $composableBuilder(
    column: $table.favorite,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get remoteId => $composableBuilder(
    column: $table.remoteId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $RecipesAnnotationComposer extends Composer<_$RecipeDatabase, Recipes> {
  $RecipesAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get boxId =>
      $composableBuilder(column: $table.boxId, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get searchText => $composableBuilder(
    column: $table.searchText,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get favorite =>
      $composableBuilder(column: $table.favorite, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<bool> get isDeleted =>
      $composableBuilder(column: $table.isDeleted, builder: (column) => column);

  GeneratedColumn<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => column,
  );

  GeneratedColumn<String> get remoteId =>
      $composableBuilder(column: $table.remoteId, builder: (column) => column);
}

class $RecipesTableManager
    extends
        RootTableManager<
          _$RecipeDatabase,
          Recipes,
          RecipeEntity,
          $RecipesFilterComposer,
          $RecipesOrderingComposer,
          $RecipesAnnotationComposer,
          $RecipesCreateCompanionBuilder,
          $RecipesUpdateCompanionBuilder,
          (
            RecipeEntity,
            BaseReferences<_$RecipeDatabase, Recipes, RecipeEntity>,
          ),
          RecipeEntity,
          PrefetchHooks Function()
        > {
  $RecipesTableManager(_$RecipeDatabase db, Recipes table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $RecipesFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $RecipesOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $RecipesAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> boxId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> searchText = const Value.absent(),
                Value<bool> favorite = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<bool> isDeleted = const Value.absent(),
                Value<bool> pendingSync = const Value.absent(),
                Value<String?> remoteId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RecipesCompanion(
                id: id,
                boxId: boxId,
                title: title,
                searchText: searchText,
                favorite: favorite,
                json: json,
                createdAt: createdAt,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                remoteId: remoteId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String boxId,
                required String title,
                required String searchText,
                required bool favorite,
                required String json,
                required int createdAt,
                required int updatedAt,
                required bool isDeleted,
                required bool pendingSync,
                Value<String?> remoteId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => RecipesCompanion.insert(
                id: id,
                boxId: boxId,
                title: title,
                searchText: searchText,
                favorite: favorite,
                json: json,
                createdAt: createdAt,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                remoteId: remoteId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<Recipes, RecipeEntity>(table),
                  BaseReferences<_$RecipeDatabase, Recipes, RecipeEntity>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $RecipesProcessedTableManager =
    ProcessedTableManager<
      _$RecipeDatabase,
      Recipes,
      RecipeEntity,
      $RecipesFilterComposer,
      $RecipesOrderingComposer,
      $RecipesAnnotationComposer,
      $RecipesCreateCompanionBuilder,
      $RecipesUpdateCompanionBuilder,
      (RecipeEntity, BaseReferences<_$RecipeDatabase, Recipes, RecipeEntity>),
      RecipeEntity,
      PrefetchHooks Function()
    >;
typedef $PantryCreateCompanionBuilder = PantryCompanion Function({
  required String id,
  required String name,
  required PantryCategory category,
  required PantryLevel level,
  Value<String?> note,
  required int usesSinceRestock,
  required int updatedAt,
  required bool isDeleted,
  required bool pendingSync,
  Value<double> fraction,
  Value<int> rowid,
});
typedef $PantryUpdateCompanionBuilder = PantryCompanion Function({
  Value<String> id,
  Value<String> name,
  Value<PantryCategory> category,
  Value<PantryLevel> level,
  Value<String?> note,
  Value<int> usesSinceRestock,
  Value<int> updatedAt,
  Value<bool> isDeleted,
  Value<bool> pendingSync,
  Value<double> fraction,
  Value<int> rowid,
});

class $PantryFilterComposer extends Composer<_$RecipeDatabase, Pantry> {
  $PantryFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<PantryCategory, PantryCategory, String>
  get category => $composableBuilder(
    column: $table.category,
    builder: (column) => ColumnWithTypeConverterFilters(column),
  );

  ColumnWithTypeConverterFilters<PantryLevel, PantryLevel, String> get level =>
      $composableBuilder(
        column: $table.level,
        builder: (column) => ColumnWithTypeConverterFilters(column),
      );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get usesSinceRestock => $composableBuilder(
    column: $table.usesSinceRestock,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get fraction => $composableBuilder(
    column: $table.fraction,
    builder: (column) => ColumnFilters(column),
  );
}

class $PantryOrderingComposer extends Composer<_$RecipeDatabase, Pantry> {
  $PantryOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get category => $composableBuilder(
    column: $table.category,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get level => $composableBuilder(
    column: $table.level,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get usesSinceRestock => $composableBuilder(
    column: $table.usesSinceRestock,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get fraction => $composableBuilder(
    column: $table.fraction,
    builder: (column) => ColumnOrderings(column),
  );
}

class $PantryAnnotationComposer extends Composer<_$RecipeDatabase, Pantry> {
  $PantryAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumnWithTypeConverter<PantryCategory, String> get category =>
      $composableBuilder(column: $table.category, builder: (column) => column);

  GeneratedColumnWithTypeConverter<PantryLevel, String> get level =>
      $composableBuilder(column: $table.level, builder: (column) => column);

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<int> get usesSinceRestock => $composableBuilder(
    column: $table.usesSinceRestock,
    builder: (column) => column,
  );

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<bool> get isDeleted =>
      $composableBuilder(column: $table.isDeleted, builder: (column) => column);

  GeneratedColumn<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => column,
  );

  GeneratedColumn<double> get fraction =>
      $composableBuilder(column: $table.fraction, builder: (column) => column);
}

class $PantryTableManager
    extends
        RootTableManager<
          _$RecipeDatabase,
          Pantry,
          PantryEntity,
          $PantryFilterComposer,
          $PantryOrderingComposer,
          $PantryAnnotationComposer,
          $PantryCreateCompanionBuilder,
          $PantryUpdateCompanionBuilder,
          (
            PantryEntity,
            BaseReferences<_$RecipeDatabase, Pantry, PantryEntity>,
          ),
          PantryEntity,
          PrefetchHooks Function()
        > {
  $PantryTableManager(_$RecipeDatabase db, Pantry table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $PantryFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $PantryOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $PantryAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<PantryCategory> category = const Value.absent(),
                Value<PantryLevel> level = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<int> usesSinceRestock = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<bool> isDeleted = const Value.absent(),
                Value<bool> pendingSync = const Value.absent(),
                Value<double> fraction = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PantryCompanion(
                id: id,
                name: name,
                category: category,
                level: level,
                note: note,
                usesSinceRestock: usesSinceRestock,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                fraction: fraction,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required PantryCategory category,
                required PantryLevel level,
                Value<String?> note = const Value.absent(),
                required int usesSinceRestock,
                required int updatedAt,
                required bool isDeleted,
                required bool pendingSync,
                Value<double> fraction = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PantryCompanion.insert(
                id: id,
                name: name,
                category: category,
                level: level,
                note: note,
                usesSinceRestock: usesSinceRestock,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                fraction: fraction,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<Pantry, PantryEntity>(table),
                  BaseReferences<_$RecipeDatabase, Pantry, PantryEntity>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $PantryProcessedTableManager =
    ProcessedTableManager<
      _$RecipeDatabase,
      Pantry,
      PantryEntity,
      $PantryFilterComposer,
      $PantryOrderingComposer,
      $PantryAnnotationComposer,
      $PantryCreateCompanionBuilder,
      $PantryUpdateCompanionBuilder,
      (PantryEntity, BaseReferences<_$RecipeDatabase, Pantry, PantryEntity>),
      PantryEntity,
      PrefetchHooks Function()
    >;
typedef $PlanCreateCompanionBuilder = PlanCompanion Function({
  required String id,
  required int epochDay,
  required PlanKind kind,
  required String title,
  Value<String?> recipeId,
  Value<int?> servings,
  Value<String?> note,
  required bool makesExtra,
  required int updatedAt,
  required bool isDeleted,
  required bool pendingSync,
  Value<MealSlot?> course,
  Value<int> rowid,
});
typedef $PlanUpdateCompanionBuilder = PlanCompanion Function({
  Value<String> id,
  Value<int> epochDay,
  Value<PlanKind> kind,
  Value<String> title,
  Value<String?> recipeId,
  Value<int?> servings,
  Value<String?> note,
  Value<bool> makesExtra,
  Value<int> updatedAt,
  Value<bool> isDeleted,
  Value<bool> pendingSync,
  Value<MealSlot?> course,
  Value<int> rowid,
});

class $PlanFilterComposer extends Composer<_$RecipeDatabase, Plan> {
  $PlanFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get epochDay => $composableBuilder(
    column: $table.epochDay,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<PlanKind, PlanKind, String> get kind =>
      $composableBuilder(
        column: $table.kind,
        builder: (column) => ColumnWithTypeConverterFilters(column),
      );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recipeId => $composableBuilder(
    column: $table.recipeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get servings => $composableBuilder(
    column: $table.servings,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get makesExtra => $composableBuilder(
    column: $table.makesExtra,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnFilters(column),
  );

  ColumnWithTypeConverterFilters<MealSlot?, MealSlot, String> get course =>
      $composableBuilder(
        column: $table.course,
        builder: (column) => ColumnWithTypeConverterFilters(column),
      );
}

class $PlanOrderingComposer extends Composer<_$RecipeDatabase, Plan> {
  $PlanOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get epochDay => $composableBuilder(
    column: $table.epochDay,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recipeId => $composableBuilder(
    column: $table.recipeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get servings => $composableBuilder(
    column: $table.servings,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get makesExtra => $composableBuilder(
    column: $table.makesExtra,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get course => $composableBuilder(
    column: $table.course,
    builder: (column) => ColumnOrderings(column),
  );
}

class $PlanAnnotationComposer extends Composer<_$RecipeDatabase, Plan> {
  $PlanAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get epochDay =>
      $composableBuilder(column: $table.epochDay, builder: (column) => column);

  GeneratedColumnWithTypeConverter<PlanKind, String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get recipeId =>
      $composableBuilder(column: $table.recipeId, builder: (column) => column);

  GeneratedColumn<int> get servings =>
      $composableBuilder(column: $table.servings, builder: (column) => column);

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<bool> get makesExtra => $composableBuilder(
    column: $table.makesExtra,
    builder: (column) => column,
  );

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<bool> get isDeleted =>
      $composableBuilder(column: $table.isDeleted, builder: (column) => column);

  GeneratedColumn<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => column,
  );

  GeneratedColumnWithTypeConverter<MealSlot?, String> get course =>
      $composableBuilder(column: $table.course, builder: (column) => column);
}

class $PlanTableManager
    extends
        RootTableManager<
          _$RecipeDatabase,
          Plan,
          PlanEntity,
          $PlanFilterComposer,
          $PlanOrderingComposer,
          $PlanAnnotationComposer,
          $PlanCreateCompanionBuilder,
          $PlanUpdateCompanionBuilder,
          (PlanEntity, BaseReferences<_$RecipeDatabase, Plan, PlanEntity>),
          PlanEntity,
          PrefetchHooks Function()
        > {
  $PlanTableManager(_$RecipeDatabase db, Plan table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $PlanFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $PlanOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $PlanAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<int> epochDay = const Value.absent(),
                Value<PlanKind> kind = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String?> recipeId = const Value.absent(),
                Value<int?> servings = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<bool> makesExtra = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<bool> isDeleted = const Value.absent(),
                Value<bool> pendingSync = const Value.absent(),
                Value<MealSlot?> course = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PlanCompanion(
                id: id,
                epochDay: epochDay,
                kind: kind,
                title: title,
                recipeId: recipeId,
                servings: servings,
                note: note,
                makesExtra: makesExtra,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                course: course,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required int epochDay,
                required PlanKind kind,
                required String title,
                Value<String?> recipeId = const Value.absent(),
                Value<int?> servings = const Value.absent(),
                Value<String?> note = const Value.absent(),
                required bool makesExtra,
                required int updatedAt,
                required bool isDeleted,
                required bool pendingSync,
                Value<MealSlot?> course = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PlanCompanion.insert(
                id: id,
                epochDay: epochDay,
                kind: kind,
                title: title,
                recipeId: recipeId,
                servings: servings,
                note: note,
                makesExtra: makesExtra,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                course: course,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<Plan, PlanEntity>(table),
                  BaseReferences<_$RecipeDatabase, Plan, PlanEntity>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $PlanProcessedTableManager =
    ProcessedTableManager<
      _$RecipeDatabase,
      Plan,
      PlanEntity,
      $PlanFilterComposer,
      $PlanOrderingComposer,
      $PlanAnnotationComposer,
      $PlanCreateCompanionBuilder,
      $PlanUpdateCompanionBuilder,
      (PlanEntity, BaseReferences<_$RecipeDatabase, Plan, PlanEntity>),
      PlanEntity,
      PrefetchHooks Function()
    >;
typedef $GroceryCreateCompanionBuilder = GroceryCompanion Function({
  required String id,
  required bool checked,
  required int sortOrder,
  required String json,
  required int updatedAt,
  required bool isDeleted,
  required bool pendingSync,
  Value<int> rowid,
});
typedef $GroceryUpdateCompanionBuilder = GroceryCompanion Function({
  Value<String> id,
  Value<bool> checked,
  Value<int> sortOrder,
  Value<String> json,
  Value<int> updatedAt,
  Value<bool> isDeleted,
  Value<bool> pendingSync,
  Value<int> rowid,
});

class $GroceryFilterComposer extends Composer<_$RecipeDatabase, Grocery> {
  $GroceryFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get checked => $composableBuilder(
    column: $table.checked,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnFilters(column),
  );
}

class $GroceryOrderingComposer extends Composer<_$RecipeDatabase, Grocery> {
  $GroceryOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get checked => $composableBuilder(
    column: $table.checked,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sortOrder => $composableBuilder(
    column: $table.sortOrder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnOrderings(column),
  );
}

class $GroceryAnnotationComposer extends Composer<_$RecipeDatabase, Grocery> {
  $GroceryAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<bool> get checked =>
      $composableBuilder(column: $table.checked, builder: (column) => column);

  GeneratedColumn<int> get sortOrder =>
      $composableBuilder(column: $table.sortOrder, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<bool> get isDeleted =>
      $composableBuilder(column: $table.isDeleted, builder: (column) => column);

  GeneratedColumn<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => column,
  );
}

class $GroceryTableManager
    extends
        RootTableManager<
          _$RecipeDatabase,
          Grocery,
          GroceryEntity,
          $GroceryFilterComposer,
          $GroceryOrderingComposer,
          $GroceryAnnotationComposer,
          $GroceryCreateCompanionBuilder,
          $GroceryUpdateCompanionBuilder,
          (
            GroceryEntity,
            BaseReferences<_$RecipeDatabase, Grocery, GroceryEntity>,
          ),
          GroceryEntity,
          PrefetchHooks Function()
        > {
  $GroceryTableManager(_$RecipeDatabase db, Grocery table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $GroceryFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $GroceryOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $GroceryAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<bool> checked = const Value.absent(),
                Value<int> sortOrder = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<bool> isDeleted = const Value.absent(),
                Value<bool> pendingSync = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => GroceryCompanion(
                id: id,
                checked: checked,
                sortOrder: sortOrder,
                json: json,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required bool checked,
                required int sortOrder,
                required String json,
                required int updatedAt,
                required bool isDeleted,
                required bool pendingSync,
                Value<int> rowid = const Value.absent(),
              }) => GroceryCompanion.insert(
                id: id,
                checked: checked,
                sortOrder: sortOrder,
                json: json,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<Grocery, GroceryEntity>(table),
                  BaseReferences<_$RecipeDatabase, Grocery, GroceryEntity>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $GroceryProcessedTableManager =
    ProcessedTableManager<
      _$RecipeDatabase,
      Grocery,
      GroceryEntity,
      $GroceryFilterComposer,
      $GroceryOrderingComposer,
      $GroceryAnnotationComposer,
      $GroceryCreateCompanionBuilder,
      $GroceryUpdateCompanionBuilder,
      (GroceryEntity, BaseReferences<_$RecipeDatabase, Grocery, GroceryEntity>),
      GroceryEntity,
      PrefetchHooks Function()
    >;
typedef $CookLogCreateCompanionBuilder = CookLogCompanion Function({
  required String id,
  required String recipeId,
  required int cookedAt,
  Value<int?> rating,
  Value<String?> note,
  Value<String?> photo,
  Value<String?> photoRef,
  Value<String?> ownerUid,
  Value<int> rowid,
});
typedef $CookLogUpdateCompanionBuilder = CookLogCompanion Function({
  Value<String> id,
  Value<String> recipeId,
  Value<int> cookedAt,
  Value<int?> rating,
  Value<String?> note,
  Value<String?> photo,
  Value<String?> photoRef,
  Value<String?> ownerUid,
  Value<int> rowid,
});

class $CookLogFilterComposer extends Composer<_$RecipeDatabase, CookLog> {
  $CookLogFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recipeId => $composableBuilder(
    column: $table.recipeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get cookedAt => $composableBuilder(
    column: $table.cookedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get rating => $composableBuilder(
    column: $table.rating,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get photo => $composableBuilder(
    column: $table.photo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get photoRef => $composableBuilder(
    column: $table.photoRef,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get ownerUid => $composableBuilder(
    column: $table.ownerUid,
    builder: (column) => ColumnFilters(column),
  );
}

class $CookLogOrderingComposer extends Composer<_$RecipeDatabase, CookLog> {
  $CookLogOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recipeId => $composableBuilder(
    column: $table.recipeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get cookedAt => $composableBuilder(
    column: $table.cookedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get rating => $composableBuilder(
    column: $table.rating,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get photo => $composableBuilder(
    column: $table.photo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get photoRef => $composableBuilder(
    column: $table.photoRef,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get ownerUid => $composableBuilder(
    column: $table.ownerUid,
    builder: (column) => ColumnOrderings(column),
  );
}

class $CookLogAnnotationComposer extends Composer<_$RecipeDatabase, CookLog> {
  $CookLogAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get recipeId =>
      $composableBuilder(column: $table.recipeId, builder: (column) => column);

  GeneratedColumn<int> get cookedAt =>
      $composableBuilder(column: $table.cookedAt, builder: (column) => column);

  GeneratedColumn<int> get rating =>
      $composableBuilder(column: $table.rating, builder: (column) => column);

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<String> get photo =>
      $composableBuilder(column: $table.photo, builder: (column) => column);

  GeneratedColumn<String> get photoRef =>
      $composableBuilder(column: $table.photoRef, builder: (column) => column);

  GeneratedColumn<String> get ownerUid =>
      $composableBuilder(column: $table.ownerUid, builder: (column) => column);
}

class $CookLogTableManager
    extends
        RootTableManager<
          _$RecipeDatabase,
          CookLog,
          CookLogEntity,
          $CookLogFilterComposer,
          $CookLogOrderingComposer,
          $CookLogAnnotationComposer,
          $CookLogCreateCompanionBuilder,
          $CookLogUpdateCompanionBuilder,
          (
            CookLogEntity,
            BaseReferences<_$RecipeDatabase, CookLog, CookLogEntity>,
          ),
          CookLogEntity,
          PrefetchHooks Function()
        > {
  $CookLogTableManager(_$RecipeDatabase db, CookLog table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $CookLogFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $CookLogOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $CookLogAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> recipeId = const Value.absent(),
                Value<int> cookedAt = const Value.absent(),
                Value<int?> rating = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<String?> photo = const Value.absent(),
                Value<String?> photoRef = const Value.absent(),
                Value<String?> ownerUid = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CookLogCompanion(
                id: id,
                recipeId: recipeId,
                cookedAt: cookedAt,
                rating: rating,
                note: note,
                photo: photo,
                photoRef: photoRef,
                ownerUid: ownerUid,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String recipeId,
                required int cookedAt,
                Value<int?> rating = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<String?> photo = const Value.absent(),
                Value<String?> photoRef = const Value.absent(),
                Value<String?> ownerUid = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CookLogCompanion.insert(
                id: id,
                recipeId: recipeId,
                cookedAt: cookedAt,
                rating: rating,
                note: note,
                photo: photo,
                photoRef: photoRef,
                ownerUid: ownerUid,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<CookLog, CookLogEntity>(table),
                  BaseReferences<_$RecipeDatabase, CookLog, CookLogEntity>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $CookLogProcessedTableManager =
    ProcessedTableManager<
      _$RecipeDatabase,
      CookLog,
      CookLogEntity,
      $CookLogFilterComposer,
      $CookLogOrderingComposer,
      $CookLogAnnotationComposer,
      $CookLogCreateCompanionBuilder,
      $CookLogUpdateCompanionBuilder,
      (CookLogEntity, BaseReferences<_$RecipeDatabase, CookLog, CookLogEntity>),
      CookLogEntity,
      PrefetchHooks Function()
    >;
typedef $MealTrainsCreateCompanionBuilder = MealTrainsCompanion Function({
  required String id,
  required String groupId,
  required String organizerUid,
  required String recipientName,
  Value<String?> address,
  Value<String?> dropoffWindow,
  Value<int?> householdSize,
  Value<String?> allergies,
  Value<String?> notes,
  required int startEpochDay,
  required int endEpochDay,
  required int daysNeededMask,
  required bool giftCardOk,
  required int createdAt,
  required int updatedAt,
  required bool isDeleted,
  required bool pendingSync,
  Value<String?> remoteId,
  Value<int> rowid,
});
typedef $MealTrainsUpdateCompanionBuilder = MealTrainsCompanion Function({
  Value<String> id,
  Value<String> groupId,
  Value<String> organizerUid,
  Value<String> recipientName,
  Value<String?> address,
  Value<String?> dropoffWindow,
  Value<int?> householdSize,
  Value<String?> allergies,
  Value<String?> notes,
  Value<int> startEpochDay,
  Value<int> endEpochDay,
  Value<int> daysNeededMask,
  Value<bool> giftCardOk,
  Value<int> createdAt,
  Value<int> updatedAt,
  Value<bool> isDeleted,
  Value<bool> pendingSync,
  Value<String?> remoteId,
  Value<int> rowid,
});

class $MealTrainsFilterComposer extends Composer<_$RecipeDatabase, MealTrains> {
  $MealTrainsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get organizerUid => $composableBuilder(
    column: $table.organizerUid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recipientName => $composableBuilder(
    column: $table.recipientName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get address => $composableBuilder(
    column: $table.address,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get dropoffWindow => $composableBuilder(
    column: $table.dropoffWindow,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get householdSize => $composableBuilder(
    column: $table.householdSize,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get allergies => $composableBuilder(
    column: $table.allergies,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get startEpochDay => $composableBuilder(
    column: $table.startEpochDay,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get endEpochDay => $composableBuilder(
    column: $table.endEpochDay,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get daysNeededMask => $composableBuilder(
    column: $table.daysNeededMask,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get giftCardOk => $composableBuilder(
    column: $table.giftCardOk,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get remoteId => $composableBuilder(
    column: $table.remoteId,
    builder: (column) => ColumnFilters(column),
  );
}

class $MealTrainsOrderingComposer
    extends Composer<_$RecipeDatabase, MealTrains> {
  $MealTrainsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get groupId => $composableBuilder(
    column: $table.groupId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get organizerUid => $composableBuilder(
    column: $table.organizerUid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recipientName => $composableBuilder(
    column: $table.recipientName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get address => $composableBuilder(
    column: $table.address,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get dropoffWindow => $composableBuilder(
    column: $table.dropoffWindow,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get householdSize => $composableBuilder(
    column: $table.householdSize,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get allergies => $composableBuilder(
    column: $table.allergies,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get startEpochDay => $composableBuilder(
    column: $table.startEpochDay,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get endEpochDay => $composableBuilder(
    column: $table.endEpochDay,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get daysNeededMask => $composableBuilder(
    column: $table.daysNeededMask,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get giftCardOk => $composableBuilder(
    column: $table.giftCardOk,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get remoteId => $composableBuilder(
    column: $table.remoteId,
    builder: (column) => ColumnOrderings(column),
  );
}

class $MealTrainsAnnotationComposer
    extends Composer<_$RecipeDatabase, MealTrains> {
  $MealTrainsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get groupId =>
      $composableBuilder(column: $table.groupId, builder: (column) => column);

  GeneratedColumn<String> get organizerUid => $composableBuilder(
    column: $table.organizerUid,
    builder: (column) => column,
  );

  GeneratedColumn<String> get recipientName => $composableBuilder(
    column: $table.recipientName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get address =>
      $composableBuilder(column: $table.address, builder: (column) => column);

  GeneratedColumn<String> get dropoffWindow => $composableBuilder(
    column: $table.dropoffWindow,
    builder: (column) => column,
  );

  GeneratedColumn<int> get householdSize => $composableBuilder(
    column: $table.householdSize,
    builder: (column) => column,
  );

  GeneratedColumn<String> get allergies =>
      $composableBuilder(column: $table.allergies, builder: (column) => column);

  GeneratedColumn<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => column);

  GeneratedColumn<int> get startEpochDay => $composableBuilder(
    column: $table.startEpochDay,
    builder: (column) => column,
  );

  GeneratedColumn<int> get endEpochDay => $composableBuilder(
    column: $table.endEpochDay,
    builder: (column) => column,
  );

  GeneratedColumn<int> get daysNeededMask => $composableBuilder(
    column: $table.daysNeededMask,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get giftCardOk => $composableBuilder(
    column: $table.giftCardOk,
    builder: (column) => column,
  );

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<bool> get isDeleted =>
      $composableBuilder(column: $table.isDeleted, builder: (column) => column);

  GeneratedColumn<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => column,
  );

  GeneratedColumn<String> get remoteId =>
      $composableBuilder(column: $table.remoteId, builder: (column) => column);
}

class $MealTrainsTableManager
    extends
        RootTableManager<
          _$RecipeDatabase,
          MealTrains,
          MealTrainEntity,
          $MealTrainsFilterComposer,
          $MealTrainsOrderingComposer,
          $MealTrainsAnnotationComposer,
          $MealTrainsCreateCompanionBuilder,
          $MealTrainsUpdateCompanionBuilder,
          (
            MealTrainEntity,
            BaseReferences<_$RecipeDatabase, MealTrains, MealTrainEntity>,
          ),
          MealTrainEntity,
          PrefetchHooks Function()
        > {
  $MealTrainsTableManager(_$RecipeDatabase db, MealTrains table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $MealTrainsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $MealTrainsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $MealTrainsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> groupId = const Value.absent(),
                Value<String> organizerUid = const Value.absent(),
                Value<String> recipientName = const Value.absent(),
                Value<String?> address = const Value.absent(),
                Value<String?> dropoffWindow = const Value.absent(),
                Value<int?> householdSize = const Value.absent(),
                Value<String?> allergies = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                Value<int> startEpochDay = const Value.absent(),
                Value<int> endEpochDay = const Value.absent(),
                Value<int> daysNeededMask = const Value.absent(),
                Value<bool> giftCardOk = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<bool> isDeleted = const Value.absent(),
                Value<bool> pendingSync = const Value.absent(),
                Value<String?> remoteId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MealTrainsCompanion(
                id: id,
                groupId: groupId,
                organizerUid: organizerUid,
                recipientName: recipientName,
                address: address,
                dropoffWindow: dropoffWindow,
                householdSize: householdSize,
                allergies: allergies,
                notes: notes,
                startEpochDay: startEpochDay,
                endEpochDay: endEpochDay,
                daysNeededMask: daysNeededMask,
                giftCardOk: giftCardOk,
                createdAt: createdAt,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                remoteId: remoteId,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String groupId,
                required String organizerUid,
                required String recipientName,
                Value<String?> address = const Value.absent(),
                Value<String?> dropoffWindow = const Value.absent(),
                Value<int?> householdSize = const Value.absent(),
                Value<String?> allergies = const Value.absent(),
                Value<String?> notes = const Value.absent(),
                required int startEpochDay,
                required int endEpochDay,
                required int daysNeededMask,
                required bool giftCardOk,
                required int createdAt,
                required int updatedAt,
                required bool isDeleted,
                required bool pendingSync,
                Value<String?> remoteId = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MealTrainsCompanion.insert(
                id: id,
                groupId: groupId,
                organizerUid: organizerUid,
                recipientName: recipientName,
                address: address,
                dropoffWindow: dropoffWindow,
                householdSize: householdSize,
                allergies: allergies,
                notes: notes,
                startEpochDay: startEpochDay,
                endEpochDay: endEpochDay,
                daysNeededMask: daysNeededMask,
                giftCardOk: giftCardOk,
                createdAt: createdAt,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                remoteId: remoteId,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<MealTrains, MealTrainEntity>(table),
                  BaseReferences<_$RecipeDatabase, MealTrains, MealTrainEntity>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $MealTrainsProcessedTableManager =
    ProcessedTableManager<
      _$RecipeDatabase,
      MealTrains,
      MealTrainEntity,
      $MealTrainsFilterComposer,
      $MealTrainsOrderingComposer,
      $MealTrainsAnnotationComposer,
      $MealTrainsCreateCompanionBuilder,
      $MealTrainsUpdateCompanionBuilder,
      (
        MealTrainEntity,
        BaseReferences<_$RecipeDatabase, MealTrains, MealTrainEntity>,
      ),
      MealTrainEntity,
      PrefetchHooks Function()
    >;
typedef $MealTrainSlotsCreateCompanionBuilder =
    MealTrainSlotsCompanion Function({
      required String id,
      required String trainId,
      required int epochDay,
      Value<String?> volunteerUid,
      Value<String?> volunteerName,
      Value<String?> dishTitle,
      Value<String?> recipeId,
      required bool takeout,
      Value<String?> note,
      required int updatedAt,
      required bool isDeleted,
      required bool pendingSync,
      Value<int> rowid,
    });
typedef $MealTrainSlotsUpdateCompanionBuilder =
    MealTrainSlotsCompanion Function({
      Value<String> id,
      Value<String> trainId,
      Value<int> epochDay,
      Value<String?> volunteerUid,
      Value<String?> volunteerName,
      Value<String?> dishTitle,
      Value<String?> recipeId,
      Value<bool> takeout,
      Value<String?> note,
      Value<int> updatedAt,
      Value<bool> isDeleted,
      Value<bool> pendingSync,
      Value<int> rowid,
    });

class $MealTrainSlotsFilterComposer
    extends Composer<_$RecipeDatabase, MealTrainSlots> {
  $MealTrainSlotsFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trainId => $composableBuilder(
    column: $table.trainId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get epochDay => $composableBuilder(
    column: $table.epochDay,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get volunteerUid => $composableBuilder(
    column: $table.volunteerUid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get volunteerName => $composableBuilder(
    column: $table.volunteerName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get dishTitle => $composableBuilder(
    column: $table.dishTitle,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get recipeId => $composableBuilder(
    column: $table.recipeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get takeout => $composableBuilder(
    column: $table.takeout,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnFilters(column),
  );
}

class $MealTrainSlotsOrderingComposer
    extends Composer<_$RecipeDatabase, MealTrainSlots> {
  $MealTrainSlotsOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trainId => $composableBuilder(
    column: $table.trainId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get epochDay => $composableBuilder(
    column: $table.epochDay,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get volunteerUid => $composableBuilder(
    column: $table.volunteerUid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get volunteerName => $composableBuilder(
    column: $table.volunteerName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get dishTitle => $composableBuilder(
    column: $table.dishTitle,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get recipeId => $composableBuilder(
    column: $table.recipeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get takeout => $composableBuilder(
    column: $table.takeout,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get isDeleted => $composableBuilder(
    column: $table.isDeleted,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => ColumnOrderings(column),
  );
}

class $MealTrainSlotsAnnotationComposer
    extends Composer<_$RecipeDatabase, MealTrainSlots> {
  $MealTrainSlotsAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get trainId =>
      $composableBuilder(column: $table.trainId, builder: (column) => column);

  GeneratedColumn<int> get epochDay =>
      $composableBuilder(column: $table.epochDay, builder: (column) => column);

  GeneratedColumn<String> get volunteerUid => $composableBuilder(
    column: $table.volunteerUid,
    builder: (column) => column,
  );

  GeneratedColumn<String> get volunteerName => $composableBuilder(
    column: $table.volunteerName,
    builder: (column) => column,
  );

  GeneratedColumn<String> get dishTitle =>
      $composableBuilder(column: $table.dishTitle, builder: (column) => column);

  GeneratedColumn<String> get recipeId =>
      $composableBuilder(column: $table.recipeId, builder: (column) => column);

  GeneratedColumn<bool> get takeout =>
      $composableBuilder(column: $table.takeout, builder: (column) => column);

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  GeneratedColumn<bool> get isDeleted =>
      $composableBuilder(column: $table.isDeleted, builder: (column) => column);

  GeneratedColumn<bool> get pendingSync => $composableBuilder(
    column: $table.pendingSync,
    builder: (column) => column,
  );
}

class $MealTrainSlotsTableManager
    extends
        RootTableManager<
          _$RecipeDatabase,
          MealTrainSlots,
          MealTrainSlotEntity,
          $MealTrainSlotsFilterComposer,
          $MealTrainSlotsOrderingComposer,
          $MealTrainSlotsAnnotationComposer,
          $MealTrainSlotsCreateCompanionBuilder,
          $MealTrainSlotsUpdateCompanionBuilder,
          (
            MealTrainSlotEntity,
            BaseReferences<
              _$RecipeDatabase,
              MealTrainSlots,
              MealTrainSlotEntity
            >,
          ),
          MealTrainSlotEntity,
          PrefetchHooks Function()
        > {
  $MealTrainSlotsTableManager(_$RecipeDatabase db, MealTrainSlots table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $MealTrainSlotsFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $MealTrainSlotsOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $MealTrainSlotsAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> trainId = const Value.absent(),
                Value<int> epochDay = const Value.absent(),
                Value<String?> volunteerUid = const Value.absent(),
                Value<String?> volunteerName = const Value.absent(),
                Value<String?> dishTitle = const Value.absent(),
                Value<String?> recipeId = const Value.absent(),
                Value<bool> takeout = const Value.absent(),
                Value<String?> note = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<bool> isDeleted = const Value.absent(),
                Value<bool> pendingSync = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => MealTrainSlotsCompanion(
                id: id,
                trainId: trainId,
                epochDay: epochDay,
                volunteerUid: volunteerUid,
                volunteerName: volunteerName,
                dishTitle: dishTitle,
                recipeId: recipeId,
                takeout: takeout,
                note: note,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String trainId,
                required int epochDay,
                Value<String?> volunteerUid = const Value.absent(),
                Value<String?> volunteerName = const Value.absent(),
                Value<String?> dishTitle = const Value.absent(),
                Value<String?> recipeId = const Value.absent(),
                required bool takeout,
                Value<String?> note = const Value.absent(),
                required int updatedAt,
                required bool isDeleted,
                required bool pendingSync,
                Value<int> rowid = const Value.absent(),
              }) => MealTrainSlotsCompanion.insert(
                id: id,
                trainId: trainId,
                epochDay: epochDay,
                volunteerUid: volunteerUid,
                volunteerName: volunteerName,
                dishTitle: dishTitle,
                recipeId: recipeId,
                takeout: takeout,
                note: note,
                updatedAt: updatedAt,
                isDeleted: isDeleted,
                pendingSync: pendingSync,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<MealTrainSlots, MealTrainSlotEntity>(table),
                  BaseReferences<
                    _$RecipeDatabase,
                    MealTrainSlots,
                    MealTrainSlotEntity
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $MealTrainSlotsProcessedTableManager =
    ProcessedTableManager<
      _$RecipeDatabase,
      MealTrainSlots,
      MealTrainSlotEntity,
      $MealTrainSlotsFilterComposer,
      $MealTrainSlotsOrderingComposer,
      $MealTrainSlotsAnnotationComposer,
      $MealTrainSlotsCreateCompanionBuilder,
      $MealTrainSlotsUpdateCompanionBuilder,
      (
        MealTrainSlotEntity,
        BaseReferences<_$RecipeDatabase, MealTrainSlots, MealTrainSlotEntity>,
      ),
      MealTrainSlotEntity,
      PrefetchHooks Function()
    >;
typedef $SyncOutboxCreateCompanionBuilder = SyncOutboxCompanion Function({
  Value<int> id,
  required String collection,
  required String docId,
  required String fieldsJson,
  required int createdAt,
  required int attempts,
  Value<String?> writerUid,
});
typedef $SyncOutboxUpdateCompanionBuilder = SyncOutboxCompanion Function({
  Value<int> id,
  Value<String> collection,
  Value<String> docId,
  Value<String> fieldsJson,
  Value<int> createdAt,
  Value<int> attempts,
  Value<String?> writerUid,
});

class $SyncOutboxFilterComposer extends Composer<_$RecipeDatabase, SyncOutbox> {
  $SyncOutboxFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get collection => $composableBuilder(
    column: $table.collection,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get docId => $composableBuilder(
    column: $table.docId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fieldsJson => $composableBuilder(
    column: $table.fieldsJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get writerUid => $composableBuilder(
    column: $table.writerUid,
    builder: (column) => ColumnFilters(column),
  );
}

class $SyncOutboxOrderingComposer
    extends Composer<_$RecipeDatabase, SyncOutbox> {
  $SyncOutboxOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get collection => $composableBuilder(
    column: $table.collection,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get docId => $composableBuilder(
    column: $table.docId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fieldsJson => $composableBuilder(
    column: $table.fieldsJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get attempts => $composableBuilder(
    column: $table.attempts,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get writerUid => $composableBuilder(
    column: $table.writerUid,
    builder: (column) => ColumnOrderings(column),
  );
}

class $SyncOutboxAnnotationComposer
    extends Composer<_$RecipeDatabase, SyncOutbox> {
  $SyncOutboxAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get collection => $composableBuilder(
    column: $table.collection,
    builder: (column) => column,
  );

  GeneratedColumn<String> get docId =>
      $composableBuilder(column: $table.docId, builder: (column) => column);

  GeneratedColumn<String> get fieldsJson => $composableBuilder(
    column: $table.fieldsJson,
    builder: (column) => column,
  );

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get attempts =>
      $composableBuilder(column: $table.attempts, builder: (column) => column);

  GeneratedColumn<String> get writerUid =>
      $composableBuilder(column: $table.writerUid, builder: (column) => column);
}

class $SyncOutboxTableManager
    extends
        RootTableManager<
          _$RecipeDatabase,
          SyncOutbox,
          SyncOutboxEntity,
          $SyncOutboxFilterComposer,
          $SyncOutboxOrderingComposer,
          $SyncOutboxAnnotationComposer,
          $SyncOutboxCreateCompanionBuilder,
          $SyncOutboxUpdateCompanionBuilder,
          (
            SyncOutboxEntity,
            BaseReferences<_$RecipeDatabase, SyncOutbox, SyncOutboxEntity>,
          ),
          SyncOutboxEntity,
          PrefetchHooks Function()
        > {
  $SyncOutboxTableManager(_$RecipeDatabase db, SyncOutbox table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $SyncOutboxFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $SyncOutboxOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $SyncOutboxAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> collection = const Value.absent(),
                Value<String> docId = const Value.absent(),
                Value<String> fieldsJson = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<int> attempts = const Value.absent(),
                Value<String?> writerUid = const Value.absent(),
              }) => SyncOutboxCompanion(
                id: id,
                collection: collection,
                docId: docId,
                fieldsJson: fieldsJson,
                createdAt: createdAt,
                attempts: attempts,
                writerUid: writerUid,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String collection,
                required String docId,
                required String fieldsJson,
                required int createdAt,
                required int attempts,
                Value<String?> writerUid = const Value.absent(),
              }) => SyncOutboxCompanion.insert(
                id: id,
                collection: collection,
                docId: docId,
                fieldsJson: fieldsJson,
                createdAt: createdAt,
                attempts: attempts,
                writerUid: writerUid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<SyncOutbox, SyncOutboxEntity>(table),
                  BaseReferences<
                    _$RecipeDatabase,
                    SyncOutbox,
                    SyncOutboxEntity
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $SyncOutboxProcessedTableManager =
    ProcessedTableManager<
      _$RecipeDatabase,
      SyncOutbox,
      SyncOutboxEntity,
      $SyncOutboxFilterComposer,
      $SyncOutboxOrderingComposer,
      $SyncOutboxAnnotationComposer,
      $SyncOutboxCreateCompanionBuilder,
      $SyncOutboxUpdateCompanionBuilder,
      (
        SyncOutboxEntity,
        BaseReferences<_$RecipeDatabase, SyncOutbox, SyncOutboxEntity>,
      ),
      SyncOutboxEntity,
      PrefetchHooks Function()
    >;
typedef $SyncOwnedCreateCompanionBuilder = SyncOwnedCompanion Function({
  required String tableName$,
  required String docId,
  required String uid,
  Value<int> rowid,
});
typedef $SyncOwnedUpdateCompanionBuilder = SyncOwnedCompanion Function({
  Value<String> tableName$,
  Value<String> docId,
  Value<String> uid,
  Value<int> rowid,
});

class $SyncOwnedFilterComposer extends Composer<_$RecipeDatabase, SyncOwned> {
  $SyncOwnedFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get tableName$ => $composableBuilder(
    column: $table.tableName$,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get docId => $composableBuilder(
    column: $table.docId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get uid => $composableBuilder(
    column: $table.uid,
    builder: (column) => ColumnFilters(column),
  );
}

class $SyncOwnedOrderingComposer extends Composer<_$RecipeDatabase, SyncOwned> {
  $SyncOwnedOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get tableName$ => $composableBuilder(
    column: $table.tableName$,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get docId => $composableBuilder(
    column: $table.docId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get uid => $composableBuilder(
    column: $table.uid,
    builder: (column) => ColumnOrderings(column),
  );
}

class $SyncOwnedAnnotationComposer
    extends Composer<_$RecipeDatabase, SyncOwned> {
  $SyncOwnedAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get tableName$ => $composableBuilder(
    column: $table.tableName$,
    builder: (column) => column,
  );

  GeneratedColumn<String> get docId =>
      $composableBuilder(column: $table.docId, builder: (column) => column);

  GeneratedColumn<String> get uid =>
      $composableBuilder(column: $table.uid, builder: (column) => column);
}

class $SyncOwnedTableManager
    extends
        RootTableManager<
          _$RecipeDatabase,
          SyncOwned,
          SyncOwnedEntity,
          $SyncOwnedFilterComposer,
          $SyncOwnedOrderingComposer,
          $SyncOwnedAnnotationComposer,
          $SyncOwnedCreateCompanionBuilder,
          $SyncOwnedUpdateCompanionBuilder,
          (
            SyncOwnedEntity,
            BaseReferences<_$RecipeDatabase, SyncOwned, SyncOwnedEntity>,
          ),
          SyncOwnedEntity,
          PrefetchHooks Function()
        > {
  $SyncOwnedTableManager(_$RecipeDatabase db, SyncOwned table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $SyncOwnedFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $SyncOwnedOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $SyncOwnedAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> tableName$ = const Value.absent(),
                Value<String> docId = const Value.absent(),
                Value<String> uid = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncOwnedCompanion(
                tableName$: tableName$,
                docId: docId,
                uid: uid,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String tableName$,
                required String docId,
                required String uid,
                Value<int> rowid = const Value.absent(),
              }) => SyncOwnedCompanion.insert(
                tableName$: tableName$,
                docId: docId,
                uid: uid,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<SyncOwned, SyncOwnedEntity>(table),
                  BaseReferences<_$RecipeDatabase, SyncOwned, SyncOwnedEntity>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $SyncOwnedProcessedTableManager =
    ProcessedTableManager<
      _$RecipeDatabase,
      SyncOwned,
      SyncOwnedEntity,
      $SyncOwnedFilterComposer,
      $SyncOwnedOrderingComposer,
      $SyncOwnedAnnotationComposer,
      $SyncOwnedCreateCompanionBuilder,
      $SyncOwnedUpdateCompanionBuilder,
      (
        SyncOwnedEntity,
        BaseReferences<_$RecipeDatabase, SyncOwned, SyncOwnedEntity>,
      ),
      SyncOwnedEntity,
      PrefetchHooks Function()
    >;
typedef $PhotoNotesCreateCompanionBuilder = PhotoNotesCompanion Function({
  required String key,
  required String uid,
  required String kind,
  required int at,
  Value<int> rowid,
});
typedef $PhotoNotesUpdateCompanionBuilder = PhotoNotesCompanion Function({
  Value<String> key,
  Value<String> uid,
  Value<String> kind,
  Value<int> at,
  Value<int> rowid,
});

class $PhotoNotesFilterComposer extends Composer<_$RecipeDatabase, PhotoNotes> {
  $PhotoNotesFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get uid => $composableBuilder(
    column: $table.uid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnFilters(column),
  );
}

class $PhotoNotesOrderingComposer
    extends Composer<_$RecipeDatabase, PhotoNotes> {
  $PhotoNotesOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get uid => $composableBuilder(
    column: $table.uid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get at => $composableBuilder(
    column: $table.at,
    builder: (column) => ColumnOrderings(column),
  );
}

class $PhotoNotesAnnotationComposer
    extends Composer<_$RecipeDatabase, PhotoNotes> {
  $PhotoNotesAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get uid =>
      $composableBuilder(column: $table.uid, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<int> get at =>
      $composableBuilder(column: $table.at, builder: (column) => column);
}

class $PhotoNotesTableManager
    extends
        RootTableManager<
          _$RecipeDatabase,
          PhotoNotes,
          PhotoNoteEntity,
          $PhotoNotesFilterComposer,
          $PhotoNotesOrderingComposer,
          $PhotoNotesAnnotationComposer,
          $PhotoNotesCreateCompanionBuilder,
          $PhotoNotesUpdateCompanionBuilder,
          (
            PhotoNoteEntity,
            BaseReferences<_$RecipeDatabase, PhotoNotes, PhotoNoteEntity>,
          ),
          PhotoNoteEntity,
          PrefetchHooks Function()
        > {
  $PhotoNotesTableManager(_$RecipeDatabase db, PhotoNotes table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $PhotoNotesFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $PhotoNotesOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $PhotoNotesAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> key = const Value.absent(),
                Value<String> uid = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<int> at = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PhotoNotesCompanion(
                key: key,
                uid: uid,
                kind: kind,
                at: at,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String key,
                required String uid,
                required String kind,
                required int at,
                Value<int> rowid = const Value.absent(),
              }) => PhotoNotesCompanion.insert(
                key: key,
                uid: uid,
                kind: kind,
                at: at,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<PhotoNotes, PhotoNoteEntity>(table),
                  BaseReferences<_$RecipeDatabase, PhotoNotes, PhotoNoteEntity>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $PhotoNotesProcessedTableManager =
    ProcessedTableManager<
      _$RecipeDatabase,
      PhotoNotes,
      PhotoNoteEntity,
      $PhotoNotesFilterComposer,
      $PhotoNotesOrderingComposer,
      $PhotoNotesAnnotationComposer,
      $PhotoNotesCreateCompanionBuilder,
      $PhotoNotesUpdateCompanionBuilder,
      (
        PhotoNoteEntity,
        BaseReferences<_$RecipeDatabase, PhotoNotes, PhotoNoteEntity>,
      ),
      PhotoNoteEntity,
      PrefetchHooks Function()
    >;

class $RecipeDatabaseManager {
  final _$RecipeDatabase _db;
  $RecipeDatabaseManager(this._db);
  $RecipesTableManager get recipes => $RecipesTableManager(_db, _db.recipes);
  $PantryTableManager get pantry => $PantryTableManager(_db, _db.pantry);
  $PlanTableManager get plan => $PlanTableManager(_db, _db.plan);
  $GroceryTableManager get grocery => $GroceryTableManager(_db, _db.grocery);
  $CookLogTableManager get cookLog => $CookLogTableManager(_db, _db.cookLog);
  $MealTrainsTableManager get mealTrains =>
      $MealTrainsTableManager(_db, _db.mealTrains);
  $MealTrainSlotsTableManager get mealTrainSlots =>
      $MealTrainSlotsTableManager(_db, _db.mealTrainSlots);
  $SyncOutboxTableManager get syncOutbox =>
      $SyncOutboxTableManager(_db, _db.syncOutbox);
  $SyncOwnedTableManager get syncOwned =>
      $SyncOwnedTableManager(_db, _db.syncOwned);
  $PhotoNotesTableManager get photoNotes =>
      $PhotoNotesTableManager(_db, _db.photoNotes);
}

class CookLogLastCookedResult {
  final String recipeId;
  final int? cookedAt;
  CookLogLastCookedResult({required this.recipeId, this.cookedAt});
}

class OutboxOthersQueuedResult {
  final String collection;
  final String docId;
  OutboxOthersQueuedResult({required this.collection, required this.docId});
}
