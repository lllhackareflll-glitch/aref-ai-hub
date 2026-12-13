import 'package:file_picker/file_picker.dart';

/// Picker type for a web <input type=file> accept list (1.1.70
/// attach fix). WhatsApp's attach input accepts images AND
/// videos AND documents; mapping that to FileType.image made
/// the picker wrong/empty. Only a single-category accept maps
/// to a typed picker; anything mixed opens the full picker.
FileType fileTypeForAccept(List<String> acceptTypes) {
  final joined = acceptTypes.join(',').toLowerCase();
  final cats = <FileType>[
    if (joined.contains('image/')) FileType.image,
    if (joined.contains('video/')) FileType.video,
    if (joined.contains('audio/')) FileType.audio,
  ];
  if (cats.length == 1 && !joined.contains('application/') &&
      !joined.contains('text/')) {
    return cats.single;
  }
  return FileType.any;
}
