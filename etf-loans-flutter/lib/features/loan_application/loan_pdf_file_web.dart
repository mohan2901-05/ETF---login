import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter/material.dart';

@JS('Blob')
extension type _Blob._(JSObject value) implements JSObject {
  external factory _Blob(JSArray<JSAny> parts, JSObject options);
}

@JS('URL.createObjectURL')
external JSString _createObjectUrl(JSObject blob);

@JS('URL.revokeObjectURL')
external void _revokeObjectUrl(JSString url);

@JS('document.createElement')
external JSObject _createElement(JSString tag);

Future<void> showLoanPdf(
  BuildContext context,
  Uint8List bytes,
  String filename, {
  required bool save,
}) async {
  final options = JSObject()..setProperty('type'.toJS, 'application/pdf'.toJS);
  final url = _createObjectUrl(_Blob(<JSAny>[bytes.toJS].toJS, options));
  try {
    if (!save) {
      await showDialog<void>(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : const AnimationStyle(duration: Duration(milliseconds: 180)),
        builder: (context) => Dialog(
          child: SizedBox(
            width: 900,
            height: MediaQuery.sizeOf(context).height * .8,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close PDF'),
                  ),
                ),
                Expanded(
                  child: HtmlElementView.fromTagName(
                    tagName: 'iframe',
                    onElementCreated: (element) {
                      (element as JSObject)
                        ..setProperty('src'.toJS, url)
                        ..setProperty('title'.toJS, filename.toJS);
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      final link = _createElement('a'.toJS)
        ..setProperty('href'.toJS, url)
        ..setProperty('download'.toJS, filename.toJS);
      link.callMethod('click'.toJS);
    }
  } finally {
    if (save) {
      Future<void>.delayed(
        const Duration(minutes: 1),
        () => _revokeObjectUrl(url),
      );
    } else {
      _revokeObjectUrl(url);
    }
  }
}
