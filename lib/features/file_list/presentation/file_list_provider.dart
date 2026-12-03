import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/file_list_repository_impl.dart';
import '../domain/file_list_repository.dart';
import '../domain/models/file_summary.dart';
import '../../settings/presentation/settings_provider.dart';
import '../../backup/presentation/backup_provider.dart';

final fileListRepositoryProvider = Provider<FileListRepository>(
  (ref) => FileListRepositoryImpl(),
);

final fileListProvider =
    AsyncNotifierProvider<FileListNotifier, List<FileSummary>>(
  FileListNotifier.new,
);

class FileListNotifier extends AsyncNotifier<List<FileSummary>> {
  @override
  Future<List<FileSummary>> build() async {
    final settings = await ref.watch(settingsProvider.future);
    return ref.read(fileListRepositoryProvider).listFiles(settings.savePath);
  }

  Future<void> rename(String filePath, String newName) async {
    final settings = await ref.read(settingsProvider.future);
    await ref.read(fileListRepositoryProvider).renameFile(filePath, newName, settings.savePath);
    ref.invalidateSelf();
  }

  Future<void> copy(String filePath, String newName) async {
    final settings = await ref.read(settingsProvider.future);
    await ref.read(fileListRepositoryProvider).copyFile(filePath, newName, settings.savePath);
    ref.invalidateSelf();
  }

  Future<void> delete(String filePath, {bool deletePhotos = false}) async {
    final settings = await ref.read(settingsProvider.future);
    await ref.read(fileListRepositoryProvider).deleteFile(
      filePath, settings.savePath, deletePhotos: deletePhotos,
    );
    // 사용자가 직접 지운 파일 → 드라이브 백업본도 다음 백업 때 휴지통으로(복원 때 되살아나지 않게).
    await ref
        .read(backupProvider.notifier)
        .queueMdDelete(filePath.split('/').last, settings.savePath);
    ref.invalidateSelf();
  }
}
