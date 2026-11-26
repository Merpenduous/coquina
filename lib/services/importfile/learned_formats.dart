// Todd's change (1.0.11): where learned import formats live. On the phone (one small JSON file) and shared with every
// Coquina user (Firestore importFormats/*, written only by the saveImportFormat function, read by anyone signed in).
// Learned formats are tried only after every built-in reader has said no.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../../importer/learned/learned_format.dart';
import '../firebase/firebase_provider.dart';

abstract class LearnedFormatsRemote {
  Future<List<LearnedFormat>> fetch();

  /// Shares a checked mapping (the server checks its shape again). Throws when it can't.
  Future<void> save(LearnedFormat f);
}

class FirestoreLearnedFormats implements LearnedFormatsRemote {
  FirestoreLearnedFormats(this._firebase);

  final FirebaseProvider _firebase;

  @override
  Future<List<LearnedFormat>> fetch() async {
    final QuerySnapshot<Map<String, dynamic>> s =
        await _firebase.firestore.collection('importFormats').limit(200).get().timeout(const Duration(seconds: 6));
    return <LearnedFormat>[
      for (final QueryDocumentSnapshot<Map<String, dynamic>> d in s.docs)
        if (LearnedFormat.fromJson(d.data(), id: d.id) != null) LearnedFormat.fromJson(d.data(), id: d.id)!,
    ];
  }

  @override
  Future<void> save(LearnedFormat f) async {
    await _firebase.functions.httpsCallable('saveImportFormat').call<Object?>(<String, Object?>{'mapping': f.toJson()});
  }
}

/// Tests and phones without Firebase.
class InMemoryLearnedFormatsRemote implements LearnedFormatsRemote {
  final List<LearnedFormat> shared = <LearnedFormat>[];
  final List<LearnedFormat> saved = <LearnedFormat>[];

  @override
  Future<List<LearnedFormat>> fetch() async => List<LearnedFormat>.of(shared);

  @override
  Future<void> save(LearnedFormat f) async {
    saved.add(f);
    shared.add(f);
  }
}

class LearnedFormatBook {
  LearnedFormatBook({this.file, LearnedFormatsRemote? remote}) : remote = remote ?? InMemoryLearnedFormatsRemote();

  final File? file;
  final LearnedFormatsRemote remote;
  List<LearnedFormat>? _local;
  List<LearnedFormat>? _shared;

  static File? fileIn(Directory? dir) =>
      dir == null ? null : File('${dir.path}${Platform.pathSeparator}learned-formats.json');

  Future<List<LearnedFormat>> _readLocal() async {
    final List<LearnedFormat>? l = _local;
    if (l != null) return l;
    final List<LearnedFormat> out = <LearnedFormat>[];
    final File? f = file;
    if (f != null) {
      try {
        if (await f.exists()) {
          final Object? j = jsonDecode(await f.readAsString());
          if (j is List) {
            for (final Object? e in j) {
              final LearnedFormat? m = LearnedFormat.fromJson(e);
              if (m != null) out.add(m);
            }
          }
        }
      } on Object {
        // a broken file: nothing learned here yet
      }
    }
    return _local = out;
  }

  /// This phone's formats, then everyone's (fetched once per run; offline = this phone's only).
  Future<List<LearnedFormat>> all() async {
    final List<LearnedFormat> mine = await _readLocal();
    if (_shared == null) {
      try {
        _shared = await remote.fetch();
      } on Object {
        _shared = null;
      }
    }
    return <LearnedFormat>[...mine, ...?_shared];
  }

  /// The first format that [fileName] / [head] look like, or null.
  Future<LearnedFormat?> match(String fileName, String head) async {
    for (final LearnedFormat f in await all()) {
      if (f.matches(fileName, head)) return f;
    }
    return null;
  }

  /// Keeps [f] on this phone (replacing one with the same markers) and shares it. Sharing is best effort.
  Future<bool> keep(LearnedFormat f) async {
    final List<LearnedFormat> l = <LearnedFormat>[
      f,
      ...(await _readLocal()).where((LearnedFormat o) =>
          !(o.container == f.container && o.mustContain.join('|') == f.mustContain.join('|'))),
    ];
    _local = l;
    final File? file0 = file;
    if (file0 != null) {
      try {
        await file0.parent.create(recursive: true);
        await file0.writeAsString(jsonEncode(<Object?>[for (final LearnedFormat x in l) x.toJson()]));
      } on Object {
        // kept for this run
      }
    }
    try {
      await remote.save(f);
      return true;
    } on Object {
      return false;
    }
  }
}
