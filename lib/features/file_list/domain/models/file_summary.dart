class FileSummary {
  final DateTime date;
  final String filePath;
  final String displayName;
  final int entryCount;
  /// entryCount 중 카운터 조과 기록(🎣, 메모 화면에서 숨김) 수
  final int catchCount;
  final String displayFolderPath; // UI 표시용 폴더 경로
  final String? address;

  const FileSummary({
    required this.date,
    required this.filePath,
    required this.displayName,
    required this.entryCount,
    this.catchCount = 0,
    this.displayFolderPath = '',
    this.address,
  });
}
