import 'package:firebase_core/firebase_core.dart';

Future<FirebaseApp>? _initializing;

Future<FirebaseApp> initializeDefaultFirebase() =>
    _initializing ??= Firebase.initializeApp().whenComplete(() {
      _initializing = null;
    });
