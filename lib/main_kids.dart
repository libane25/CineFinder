import 'kids.dart';
import 'main.dart' as app;

/// CineFinderKids entrypoint: same design/app, kids filter locked on.
/// Built with: flutter build apk --flavor kids -t lib/main_kids.dart
Future<void> main() async {
  KidsConfig.enabled = true;
  await app.main();
}
