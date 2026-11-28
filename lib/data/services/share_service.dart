import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Opens the Android share sheet. Behind an interface so tests can fake it.
abstract class ShareService {
  Future<void> shareText(String text, {String? subject});

  /// Writes [bytes] to a temporary file named [fileName] and shares it.
  Future<void> shareFile(Uint8List bytes, String fileName, {required String mimeType});
}

class SharePlusShareService implements ShareService {
  @override
  Future<void> shareText(String text, {String? subject}) async {
    await SharePlus.instance.share(ShareParams(text: text, subject: subject));
  }

  @override
  Future<void> shareFile(Uint8List bytes, String fileName, {required String mimeType}) async {
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}${Platform.pathSeparator}$fileName');
    await file.writeAsBytes(bytes, flush: true);
    // Not deleted straight away: the receiving app may read it after the
    // share sheet closes. The same name is overwritten on the next share and
    // the OS clears the temporary directory.
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path, mimeType: mimeType)]),
    );
  }
}
