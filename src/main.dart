import 'downloads_screen.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:share_plus/share_plus.dart';

import 'advanced_merge_screen.dart';
import 'app_theme.dart';
import 'advanced_split_screen.dart';
import 'compression_screen.dart';
import 'ocr_screen.dart';
import 'onboarding_screen.dart';
import 'page_organizer_screen.dart';
import 'pdf_to_jpg_screen.dart';
import 'security_screen.dart';
import 'settings_screen.dart';
import 'settings_store.dart';
import 'telemetry_service.dart';
import 'signature_placement_screen.dart';
import 'ads_service.dart';
import 'file_store.dart';
import 'home_tools.dart';
import 'removed_pdfs_screen.dart';
import 'live_scanner_screen.dart';
import 'lru_future_cache.dart';
import 'pdf_service.dart';
import 'pdf_user_error.dart';
import 'pdf_password_dialog.dart';
import 'pdf_name_dialog.dart';
import 'pdf_viewer.dart';
import 'scan_draft_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const PDFMateApp());
  unawaited(_initializeTelemetry());
}

Future<void> _initializeTelemetry() async {
  await TelemetryService.instance.initialize();
  AdsService.instance.configureInterstitialFrequency(
    TelemetryService.instance.interstitialEvery,
  );
  AdsService.instance.configureAppOpenEnabled(
    TelemetryService.instance.appOpenEnabled,
  );
}

class PDFMateApp extends StatefulWidget {
  const PDFMateApp({super.key, this.settingsStore});
  final AppSettingsStore? settingsStore;

  @override
  State<PDFMateApp> createState() => _PDFMateAppState();
}

class _PDFMateAppState extends State<PDFMateApp> {
  late final AppSettingsStore _settings = widget.settingsStore ?? AppSettingsStore();

  bool _ready = false;
  bool _loadingSettings = false;
  String? _settingsError;
  bool _onboardingComplete = false;
  bool _autoSaveDownloads = true;
  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    if (_loadingSettings) return;
    _loadingSettings = true;
    if (mounted) setState(() => _settingsError = null);
    try {
      final values = await Future.wait<Object>([
        _settings.loadThemeMode(),
        _settings.loadAutoSaveDownloads(),
        _settings.isOnboardingComplete(),
      ]);
      if (!mounted) return;
      setState(() {
        _themeMode = values[0] as ThemeMode;
        _autoSaveDownloads = values[1] as bool;
        _onboardingComplete = values[2] as bool;
        _ready = true;
      });
    } catch (_) {
      if (mounted) setState(() => _settingsError = 'Could not load settings.');
    } finally {
      _loadingSettings = false;
    }
  }

  Future<void> _setTheme(ThemeMode mode) async {
    await _settings.saveThemeMode(mode);
    if (mounted) setState(() => _themeMode = mode);
  }

  Future<void> _setAutoSave(bool value) async {
    await _settings.saveAutoSaveDownloads(value);
    if (mounted) setState(() => _autoSaveDownloads = value);
  }

  Future<void> _finishOnboarding() async {
    await _settings.completeOnboarding();
    if (mounted) setState(() => _onboardingComplete = true);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ScanLumo',
      theme: pdfMateTheme(Brightness.light),
      darkTheme: pdfMateTheme(Brightness.dark),
      themeMode: _themeMode,
      home: !_ready
          ? _LaunchScreen(error: _settingsError, onRetry: _loadSettings)
          : !_onboardingComplete
          ? OnboardingScreen(onFinished: _finishOnboarding)
          : HomeScreen(
              themeMode: _themeMode,
              autoSaveDownloads: _autoSaveDownloads,
              onThemeChanged: _setTheme,
              onAutoSaveChanged: _setAutoSave,
            ),
    );
  }
}

class _LaunchScreen extends StatelessWidget {
  const _LaunchScreen({this.error, required this.onRetry});
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(26),
              ),
              child: Icon(
                Icons.picture_as_pdf_rounded,
                color: colors.onPrimary,
                size: 52,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'ScanLumo',
              style: Theme.of(
                context,
              ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 18),
            if (error != null) ...[
              Text(error!, textAlign: TextAlign.center),
              TextButton(onPressed: onRetry, child: const Text('Retry')),
            ] else const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
          ],
        ),
      ),
    );
  }
}

enum PdfSortMode { newest, name, size }

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.themeMode,
    required this.autoSaveDownloads,
    required this.onThemeChanged,
    required this.onAutoSaveChanged,
  });

  final ThemeMode themeMode;
  final bool autoSaveDownloads;
  final Future<void> Function(ThemeMode mode) onThemeChanged;
  final Future<void> Function(bool value) onAutoSaveChanged;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final PdfService _service = PdfService();
  final PdfFileStore _store = PdfFileStore();
  final TextEditingController _search = TextEditingController();

  List<PdfRecord> _files = [];
  String? _libraryError;
  int _libraryLoadGeneration = 0;
  final Map<String, int> _fileSizes = {};
  final LruFutureCache<String, Uint8List?> _thumbnailFutures =
      LruFutureCache<String, Uint8List?>(capacity: 32);
  PdfSortMode _sortMode = PdfSortMode.newest;
  bool _favoritesOnly = false;
  bool _busy = false;
  BannerAd? _banner;
  bool _externalAction = false;

  @override
  void initState() {
    super.initState();
    unawaited(_service.cleanupStaleTemporaryFiles());
    _recoverFiles();
    _search.addListener(() => setState(() {}));
    AdsService.instance.adsAllowed.addListener(_refreshBanner);
    AdsService.instance.appOpenAllowed = () => mounted && !_busy &&
        ModalRoute.of(context)?.isCurrent == true && !_externalAction;
    _initializeAds();
  }

  Future<void> _initializeAds() async {
    try {
      await AdsService.instance.initialize();
    } catch (e) {
      debugPrint('Ads initialization unavailable: $e');
    }
    if (!mounted) return;
    _refreshBanner();
  }

  void _refreshBanner() {
    if (!mounted) return;
    final ads = AdsService.instance;
    ads.releaseBanner(_banner);
    _banner = ads.createBanner(
      onChanged: () {
        if (!mounted) return;
        setState(() {
          if (_banner != null && !ads.isBannerActive(_banner!)) _banner = null;
        });
      },
    );
    setState(() {});
  }

  @override
  void dispose() {
    _thumbnailFutures.clear();
    AdsService.instance.adsAllowed.removeListener(_refreshBanner);
    AdsService.instance.releaseBanner(_banner);
    _search.dispose();
    super.dispose();
  }

  Future<void> _recoverFiles() async {
    try {
      final outputs = await _service.recoverableOutputs();
      await _store.recoverMissing([for (final file in outputs)
        PdfRecord(path: file.path, name: file.uri.pathSegments.last,
          createdAt: await file.lastModified())]);
      await _loadFiles();
      await _offerScanRecovery();
    } catch (_) {
      if (mounted) setState(() => _libraryError = 'Recovery failed. Restart to retry; your files are retained.');
    }
  }

  Future<void> _loadFiles() async {
    final generation = ++_libraryLoadGeneration;
    try {
      final files = await _store.load();
      final sizes = <String, int>{};
      await Future.wait([
        for (final record in files)
          () async {
            try {
              sizes[record.path] = await File(record.path).length();
            } catch (_) {
              sizes[record.path] = 0;
            }
          }(),
      ]);

      // The cache is bounded; clear entries when the document list changes so
      // renamed/deleted PDFs cannot leave stale thumbnail data behind.
      if (!mounted || generation != _libraryLoadGeneration) return;
      _thumbnailFutures.clear();

      if (mounted && generation == _libraryLoadGeneration) {
        setState(() {
          _libraryError = null;
          _files = files;
          _fileSizes
            ..clear()
            ..addAll(sizes);
        });
      }
    } catch (_) {
      if (mounted && generation == _libraryLoadGeneration) {
        setState(() => _libraryError = 'Could not load your PDF library.');
      }
    }
  }

  Future<Uint8List?> _loadThumbnail(String path, PdfOperationControl control) async {
    try {
      return await _service.renderFirstThumbnail(File(path), width: 150, control: control);
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _thumbnail(String path) {
    final control = PdfOperationControl();
    return _thumbnailFutures.getOrCreate(path, () => _loadThumbnail(path, control),
        onDiscard: control.cancel);
  }

  String _formatFileSize(int bytes) {
    const kb = 1024;
    const mb = kb * 1024;
    if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
    if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  final Set<String> _recordOperations = {};

  Future<void> _toggleFavorite(PdfRecord record) async {
    if (!_recordOperations.add(record.path)) return;
    try {
    await _store.setFavorite(record.path, !record.favorite);
    await _loadFiles();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not update favorite: $e')));
    } finally { _recordOperations.remove(record.path); }
  }

  Future<void> _showDownloadsFailure(
    File file,
    Object error, {
    bool automatic = true,
  }) async {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentMaterialBanner();
    messenger.showMaterialBanner(
      MaterialBanner(
        content: Text(
          automatic
              ? 'PDF is safe inside ScanLumo, but the Downloads backup failed. '
                    'Retry to create the external copy.'
              : 'Could not save the PDF to Downloads: $error',
        ),
        actions: [
          TextButton(
            onPressed: messenger.hideCurrentMaterialBanner,
            child: const Text('DISMISS'),
          ),
          FilledButton.tonal(
            onPressed: () async {
              try {
                await _service.savePdfToDownloads(file);
                if (!mounted) return;
                messenger.hideCurrentMaterialBanner();
                messenger.showSnackBar(
                  const SnackBar(
                    content: Text('Saved copy to Download/PDFMate'),
                  ),
                );
              } catch (retryError) {
                if (!mounted) return;
                messenger.hideCurrentMaterialBanner();
                unawaited(
                  _showDownloadsFailure(file, retryError, automatic: false),
                );
              }
            },
            child: const Text('RETRY'),
          ),
        ],
      ),
    );
  }

  Future<void> _saveCopyToDownloads(File file) async {
    try {
      await _service.savePdfToDownloads(file);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Saved copy to Download/PDFMate')),
      );
    } catch (error) {
      await _showDownloadsFailure(file, error, automatic: false);
    }
  }

  Future<void> _register(
    File file, {
    String? displayName,
    bool autoExport = true,
  }) async {
    final record = PdfRecord(
      path: file.path,
      name: displayName ?? file.uri.pathSegments.last,
      createdAt: DateTime.now(),
    );
    await _store.add(record);

    if (!mounted) return;
    if (autoExport && widget.autoSaveDownloads) {
      try {
        await _service.savePdfToDownloads(file);
      } catch (error) {
        await _showDownloadsFailure(file, error);
      }
    }

    await _loadFiles();
  }

  Future<void> _importPdf() async {
    if (_busy || _externalAction) return;
    _externalAction = true;
    setState(() => _busy = true);
    try {
      final imported = await _service.pickAndImportPdf();
      if (imported == null || !mounted) return;
      final (file, name) = imported;
      // Opening an existing PDF should not silently copy it to public Downloads.
      await _register(file, displayName: name, autoExport: false);
      if (mounted) _openPath(file.path, name);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to open this PDF. Check the file and try again.'),
          ),
        );
      }
    } finally {
      _externalAction = false;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runFileTask(String label, Future<File?> Function() task) async {
    setState(() => _busy = true);
    try {
      final output = await task();
      if (output == null) return;
      await _register(output);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$label complete'),
          action: SnackBarAction(
            label: 'Open',
            onPressed: () =>
                _openPath(output.path, output.uri.pathSegments.last),
          ),
        ),
      );
      await AdsService.instance.recordCompletedOperation();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$label failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  final _scanDrafts = ScanDraftStore();

  Future<void> _offerScanRecovery() async {
    final drafts = await _scanDrafts.recover();
    for (final pages in drafts) {
      if (!mounted) return;
      final choice = await showDialog<String>(context: context, builder: (context) => AlertDialog(
        title: const Text('Recover unsaved scan'),
        content: Text('${pages.length} captured pages are safe. Save them now?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, 'later'), child: const Text('Later')),
          TextButton(onPressed: () => Navigator.pop(context, 'discard'), child: const Text('Discard')),
          FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: const Text('Save PDF')),
        ],
      ));
      if (choice == 'discard') await _scanDrafts.discard(pages);
      if (choice == 'save') await _saveScan(pages);
    }
  }

  Future<void> _scan({bool photoMode = false}) async {
    final pages = await Navigator.of(context).push<List<String>>(
      MaterialPageRoute(builder: (_) => LiveScannerScreen(photoMode: photoMode)),
    );
    if (pages == null || pages.isEmpty || !mounted) return;
    final format = await showDialog<String>(context: context, builder: (context) => SimpleDialog(
      title: const Text('Save captured images'),
      children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'jpg'), child: const Text('Save JPG images to Gallery')),
        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'pdf'), child: const Text('Convert to PDF')),
        SimpleDialogOption(onPressed: () => Navigator.pop(context, 'both'), child: const Text('Save JPG images, then create PDF')),
      ],
    ));
    if (format != null) await _saveCaptured(pages, format);
  }

  Future<void> _saveCaptured(List<String> pages, String format) async {
    if (!mounted || _busy) return;
    if (format == 'pdf') { await _saveScan(pages); return; }
    setState(() => _busy = true);
    var saved = false;
    try {
      await _scanDrafts.exportJpgs(pages, _service.saveJpgToGallery);
      if (format == 'jpg') { await _scanDrafts.discard(pages); }
      saved = true;
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved ${pages.length} JPG image(s) to Gallery'))); }
    } catch (error) {
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          '${friendlyPdfError(error, 'Could not export all JPG images.')} '
          'Captured images are retained.',
        ),
        action: SnackBarAction(label: 'Retry', onPressed: () => _saveCaptured(pages, format)),
      )); }
    } finally { if (mounted) setState(() => _busy = false); }
    if (saved && format == 'both') { await _saveScan(pages); }
  }

  Future<void> _saveScan(List<String> pages) async {
    if (!mounted || _busy) return;
    setState(() => _busy = true);
    try {
      final destination = await _scanDrafts.reserveOutput(pages);
      final output = await _scanDrafts.completedOutput(pages) ??
          await _service.createScannedPdfFromFiles(pages, destination: destination);
      await _register(output);
      await _scanDrafts.discard(pages);
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved ${pages.length}-page scan'),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(
            label: 'Open PDF',
            onPressed: () => _openPath(output.path, output.uri.pathSegments.last),
          ),
        ),
      ); }
    } catch (error) {
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          '${friendlyPdfError(error, 'Could not save the scan.')} '
          'Captured pages are retained.',
        ),
        duration: const Duration(seconds: 15),
        action: SnackBarAction(label: 'Retry', onPressed: () => _saveScan(pages)),
      )); }
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _imagesToPdf() =>
      _runFileTask('Image to PDF', _service.imagesToPdf);

  Future<void> _completeAdvancedFile(String label, File? output) async {
    if (output == null) return;
    if (mounted) setState(() => _busy = true);
    try {
      await _register(output);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$label complete'),
          action: SnackBarAction(
            label: 'Open',
            onPressed: () =>
                _openPath(output.path, output.uri.pathSegments.last),
          ),
        ),
      );
      await AdsService.instance.recordCompletedOperation();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$label failed: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _compress() async {
    final output = await Navigator.of(context).push<File>(
      MaterialPageRoute(builder: (_) => CompressionScreen(service: _service)),
    );
    await _completeAdvancedFile('Compression', output);
  }

  Future<void> _merge() async {
    final output = await Navigator.of(context).push<File>(
      MaterialPageRoute(builder: (_) => AdvancedMergeScreen(service: _service)),
    );
    await _completeAdvancedFile('Merge', output);
  }

  Future<void> _split() async {
    final outputs = await Navigator.of(context).push<List<File>>(
      MaterialPageRoute(builder: (_) => AdvancedSplitScreen(service: _service)),
    );
    if (outputs == null || outputs.isEmpty) return;
    if (!mounted) {
      for (final output in outputs) {
        try { await output.delete(); } catch (_) {}
      }
      return;
    }

    setState(() => _busy = true);
    try {
      await _store.addMany([
        for (final output in outputs)
          PdfRecord(
            path: output.path,
            name: output.uri.pathSegments.last,
            createdAt: DateTime.now(),
          ),
      ]);
      await _loadFiles();
      if (widget.autoSaveDownloads) {
        for (final output in outputs) {
          try {
            await _service.savePdfToDownloads(output);
          } catch (error) {
            await _showDownloadsFailure(output, error);
          }
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Created ${outputs.length} split PDF(s)')),
      );
      await AdsService.instance.recordCompletedOperation();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Split registration failed: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _organize() async {
    final output = await Navigator.of(context).push<File>(
      MaterialPageRoute(builder: (_) => PageOrganizerScreen(service: _service)),
    );
    await _completeAdvancedFile('Page organization', output);
  }

  Future<void> _signPdf() async {
    final output = await Navigator.of(context).push<File>(
      MaterialPageRoute(
        builder: (_) => SignaturePlacementScreen(service: _service),
      ),
    );
    await _completeAdvancedFile('Signature', output);
  }

  Future<void> _security(SecurityMode mode) async {
    final output = await Navigator.of(context).push<File>(
      MaterialPageRoute(
        builder: (_) => SecurityScreen(service: _service, initialMode: mode),
      ),
    );
    await _completeAdvancedFile(
      mode == SecurityMode.protect ? 'PDF protection' : 'PDF unlock',
      output,
    );
  }

  Future<void> _ocrPdf() async {
    final output = await Navigator.of(context).push<File>(
      MaterialPageRoute(builder: (_) => OcrScreen(service: _service)),
    );
    await _completeAdvancedFile('Searchable PDF', output);
  }

  Future<void> _pdfToJpg() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => PdfToJpgScreen(service: _service)),
    );
  }

  Future<void> _extractPdfText() async {
    setState(() => _busy = true);
    File? textFile;
    try {
      final result = await _service.extractPdfTextToFile(requestPassword: (wrong) async {
        if (!mounted) return null;
        return askPdfPassword(context,
          title: wrong ? 'Wrong password. Try again' : 'PDF password');
      });
      if (result == null) return;
      textFile = result.$1;
      final text = result.$2;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Embedded PDF text preview'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: SelectableText(
                text.trim().isEmpty
                    ? 'No embedded text found. Use OCR for scanned pages.'
                    : text,
              ),
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                try {
                  await SharePlus.instance.share(ShareParams(files: [XFile(textFile!.path)]));
                } catch (error) {
                  if (context.mounted) { ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Sharing failed. Please retry: $error'))); }
                }
              },
              icon: const Icon(Icons.share_outlined),
              label: const Text('Share full text'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Text extraction failed: $e')));
      }
    } finally {
      await _service.secureDeleteTemporary(textFile);
      if (mounted) setState(() => _busy = false);
    }
  }

  void _open(PdfRecord record) => _openPath(record.path, record.name);

  void _openPath(String path, String title) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PdfViewerScreen(path: path, title: title),
      ),
    );
  }

  Future<void> _share(PdfRecord record) async {
    if (_externalAction) return;
    _externalAction = true;
    try {
      await SharePlus.instance.share(ShareParams(files: [XFile(record.path)], text: 'Created with ScanLumo'));
    } catch (error) {
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Sharing failed. Please retry: $error'))); }
    } finally { _externalAction = false; }
  }

  Future<void> _export(PdfRecord record) async {
    if (_externalAction) return;
    _externalAction = true;
    try {
      final uri = await _service.exportPdf(File(record.path), record.name);
      if (!mounted || uri == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PDF exported successfully')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Export failed: $e')));
      }
    } finally { _externalAction = false; }
  }

  Future<void> _rename(PdfRecord record) async {
    final current = record.name.replaceFirst(
      RegExp(r'\.pdf$', caseSensitive: false),
      '',
    );
    final value = await askPdfName(context, initialName: current);
    if (value == null) return;

    try {
      await _store.renameRecord(
        record,
        _service.renameDestination(File(record.path), value).path,
        () => _service.renamePdf(File(record.path), value),
      );
      await _loadFiles();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Rename failed: $e')));
      }
    }
  }

  Future<void> _delete(PdfRecord record) async {
    if (!_recordOperations.add(record.path)) return;
    try {
    final confirmed = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove PDF'),
        content: Text('${record.name}\n\nRemove from My PDFs keeps the file on your device. Delete from device permanently removes this file.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'device'),
            child: const Text('Delete from device'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'library'),
            child: const Text('Remove from My PDFs'),
          ),
        ],
      ),
    );
    if (confirmed == null) return;
    final file = File(record.path);
    if (confirmed == 'device') {
      if (await file.exists()) await file.delete();
      await _store.remove(record.path);
    } else {
      await _store.removeFromLibrary(record.path);
    }
    await _loadFiles();
    if (confirmed == 'library' && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('Removed from My PDFs. Storage file kept.'),
        action: SnackBarAction(label: 'Undo', onPressed: () async {
          try {
            await _store.restoreRemoved(record);
            await _loadFiles();
          } catch (_) {
            if (mounted) { ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Could not restore PDF. Try Removed PDFs.'))); }
          }
        })));
    }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete PDF: $e')));
    } finally { _recordOperations.remove(record.path); }
  }

  List<PdfRecord> get _filtered {
    final query = _search.text.trim().toLowerCase();
    final result = _files.where((record) {
      if (_favoritesOnly && !record.favorite) return false;
      if (query.isNotEmpty && !record.name.toLowerCase().contains(query)) {
        return false;
      }
      return true;
    }).toList();

    switch (_sortMode) {
      case PdfSortMode.newest:
        result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case PdfSortMode.name:
        result.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
      case PdfSortMode.size:
        result.sort(
          (a, b) =>
              (_fileSizes[b.path] ?? 0).compareTo(_fileSizes[a.path] ?? 0),
        );
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final files = _filtered;
    return Scaffold(
      appBar: AppBar(
        title: LayoutBuilder(builder: (context, constraints) {
          // Preserve the wordmark when action buttons consume narrow widths.
          final compact = constraints.maxWidth < 190;
          return Row(children: [
            if (!compact) ...[
              const Icon(Icons.picture_as_pdf_rounded),
              const SizedBox(width: 10),
            ],
            Flexible(child: Text(
              'ScanLumo Beta',
              style: compact
                  ? Theme.of(context).textTheme.titleMedium
                  : null,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )),
          ]);
        }),
        actions: [
          IconButton(tooltip: 'Downloads/PDFMate', icon: const Icon(Icons.folder_open),
            onPressed: _busy ? null : () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const DownloadsScreen()))),
          IconButton(tooltip: 'Removed PDFs', icon: const Icon(Icons.restore_page_outlined),
            onPressed: _busy ? null : () async {
              await Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => RemovedPdfsScreen(store: _store)));
              await _loadFiles();
            }),
          if (AdsService.instance.privacyOptionsRequired)
            IconButton(
              tooltip: 'Privacy choices',
              onPressed: AdsService.instance.showPrivacyOptions,
              icon: const Icon(Icons.privacy_tip_outlined),
            ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () async {
              await Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => SettingsScreen(
                    themeMode: widget.themeMode,
                    autoSaveDownloads: widget.autoSaveDownloads,
                    onThemeChanged: widget.onThemeChanged,
                    onAutoSaveChanged: widget.onAutoSaveChanged,
                  ),
                ),
              );
              if (mounted) setState(() {});
            },
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            RefreshIndicator(
              onRefresh: _loadFiles,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 110),
                children: [
                  if (_libraryError != null)
                    Card(child: ListTile(
                      title: Text(_libraryError!),
                      trailing: TextButton(onPressed: _loadFiles,
                          child: const Text('Retry')),
                    )),
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: color.primary,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Scan. Organize. Share.',
                          style: Theme.of(context).textTheme.headlineMedium
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: color.onPrimary,
                              ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Scan a document or open a PDF from your device.',
                          style: TextStyle(color: color.onPrimary),
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: color.surface,
                              foregroundColor: color.primary,
                              padding: const EdgeInsets.symmetric(vertical: 16),
                            ),
                            onPressed: _busy ? null : _scan,
                            icon: const Icon(Icons.document_scanner_rounded),
                            label: const Text('Scan document'),
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: color.onPrimary,
                              side: BorderSide(color: color.onPrimary),
                              padding: const EdgeInsets.symmetric(vertical: 16),
                            ),
                            onPressed: _busy ? null : _importPdf,
                            icon: const Icon(Icons.folder_open_rounded),
                            label: const Text('Open PDF'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    'PDF tools',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ResponsiveToolGrid(
                    children: [
                      HomeToolCard(
                        icon: Icons.camera_alt_outlined,
                        title: 'Camera photo', subtitle: 'Original photo • JPG / PDF',
                        onTap: _busy ? null : () => _scan(photoMode: true),
                      ),
                      HomeToolCard(
                        icon: Icons.image_rounded,
                        title: 'Image to PDF',
                        subtitle: 'Photos into a PDF',
                        onTap: _busy ? null : _imagesToPdf,
                      ),
                      HomeToolCard(
                        icon: Icons.compress_rounded,
                        title: 'Compress PDF',
                        subtitle: '3 quality levels',
                        onTap: _busy ? null : _compress,
                      ),
                      HomeToolCard(
                        icon: Icons.call_merge_rounded,
                        title: 'Merge PDF',
                        subtitle: 'Preview + reorder',
                        onTap: _busy ? null : _merge,
                      ),
                      HomeToolCard(
                        icon: Icons.content_cut_rounded,
                        title: 'Split PDF',
                        subtitle: 'Custom page ranges',
                        onTap: _busy ? null : _split,
                      ),
                      HomeToolCard(
                        icon: Icons.view_module_rounded,
                        title: 'Organize pages',
                        subtitle: 'Reorder / rotate / delete',
                        onTap: _busy ? null : _organize,
                      ),
                      HomeToolCard(
                        icon: Icons.manage_search_rounded,
                        title: 'OCR PDF',
                        subtitle: 'Multilingual + searchable',
                        onTap: _busy ? null : _ocrPdf,
                      ),
                      HomeToolCard(
                        icon: Icons.draw_rounded,
                        title: 'Sign PDF',
                        subtitle: 'Move / resize / rotate',
                        onTap: _busy ? null : _signPdf,
                      ),
                      HomeToolCard(
                        icon: Icons.lock_rounded,
                        title: 'Protect PDF',
                        subtitle: 'AES-256 + permissions',
                        onTap: _busy
                            ? null
                            : () => _security(SecurityMode.protect),
                      ),
                      HomeToolCard(
                        icon: Icons.lock_open_rounded,
                        title: 'Unlock PDF',
                        subtitle: 'Remove password',
                        onTap: _busy
                            ? null
                            : () => _security(SecurityMode.unlock),
                      ),
                      HomeToolCard(
                        icon: Icons.photo_library_outlined,
                        title: 'PDF to JPG',
                        subtitle: 'Preview + Gallery',
                        onTap: _busy ? null : _pdfToJpg,
                      ),
                      HomeToolCard(
                        icon: Icons.text_fields_rounded,
                        title: 'Extract text',
                        subtitle: 'Embedded text',
                        onTap: _busy ? null : _extractPdfText,
                      ),
                      HomeToolCard(
                        icon: Icons.visibility_rounded,
                        title: 'PDF viewer',
                        subtitle: 'Search + thumbnails',
                        onTap: _busy ? null : _importPdf,
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  TextField(
                    controller: _search,
                    decoration: const InputDecoration(
                      hintText: 'Search your PDFs',
                      prefixIcon: Icon(Icons.search_rounded),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Text(
                        'My PDFs',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: _favoritesOnly
                            ? 'Show all PDFs'
                            : 'Show favorites',
                        onPressed: () =>
                            setState(() => _favoritesOnly = !_favoritesOnly),
                        icon: Icon(
                          _favoritesOnly
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                        ),
                      ),
                      PopupMenuButton<PdfSortMode>(
                        tooltip: 'Sort PDFs',
                        initialValue: _sortMode,
                        onSelected: (value) =>
                            setState(() => _sortMode = value),
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: PdfSortMode.newest,
                            child: Text('Newest first'),
                          ),
                          PopupMenuItem(
                            value: PdfSortMode.name,
                            child: Text('Name A–Z'),
                          ),
                          PopupMenuItem(
                            value: PdfSortMode.size,
                            child: Text('Largest first'),
                          ),
                        ],
                        icon: const Icon(Icons.sort_rounded),
                      ),
                      Text('${files.length}'),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (files.isEmpty && _libraryError == null)
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: color.surface,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _favoritesOnly
                                ? Icons.star_border_rounded
                                : Icons.folder_open_rounded,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _favoritesOnly
                                  ? 'No favorite PDFs yet.'
                                  : 'No saved PDFs yet.',
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    ...files.map(
                      (item) => Builder(
                        builder: (context) => Card(
                          child: ListTile(
                            onTap: () => _open(item),
                            leading: FutureBuilder<Uint8List?>(
                              future: _thumbnail(item.path),
                              builder: (context, snapshot) {
                                final bytes = snapshot.data;
                                return SizedBox(
                                  width: 46,
                                  height: 58,
                                  child: bytes == null
                                      ? DecoratedBox(
                                          decoration: BoxDecoration(
                                            color:
                                                color.surfaceContainerHighest,
                                            borderRadius: BorderRadius.circular(
                                              7,
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.picture_as_pdf_rounded,
                                          ),
                                        )
                                      : ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            7,
                                          ),
                                          child: Image.memory(
                                            bytes,
                                            fit: BoxFit.cover,
                                          ),
                                        ),
                                );
                              },
                            ),
                            title: Row(
                              children: [
                                if (item.favorite) ...[
                                  const Icon(Icons.star_rounded, size: 16),
                                  const SizedBox(width: 4),
                                ],
                                Expanded(
                                  child: Text(
                                    item.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Text(
                              '${_formatFileSize(_fileSizes[item.path] ?? 0)} • '
                              '${item.createdAt.day.toString().padLeft(2, '0')}/'
                              '${item.createdAt.month.toString().padLeft(2, '0')}/'
                              '${item.createdAt.year}',
                            ),
                            trailing: PopupMenuButton<String>(
                              onSelected: (value) {
                                if (value == 'favorite') {
                                  _toggleFavorite(item);
                                }
                                if (value == 'share') _share(item);
                                if (value == 'downloads') {
                                  unawaited(
                                    _saveCopyToDownloads(File(item.path)),
                                  );
                                }
                                if (value == 'export') _export(item);
                                if (value == 'rename') _rename(item);
                                if (value == 'delete') _delete(item);
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: 'favorite',
                                  child: Text(
                                    item.favorite
                                        ? 'Remove from favorites'
                                        : 'Add to favorites',
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'share',
                                  child: Text('Share'),
                                ),
                                const PopupMenuItem(
                                  value: 'downloads',
                                  child: Text('Save copy to Downloads'),
                                ),
                                const PopupMenuItem(
                                  value: 'export',
                                  child: Text('Export / Save As'),
                                ),
                                const PopupMenuItem(
                                  value: 'rename',
                                  child: Text('Rename'),
                                ),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Text('Delete'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_banner != null) ...[
                    const SizedBox(height: 20),
                    Center(
                      child: SizedBox(
                        width: _banner!.size.width.toDouble(),
                        height: _banner!.size.height.toDouble(),
                        child: AdWidget(ad: _banner!),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (_busy)
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black26,
                  child: const Center(child: CircularProgressIndicator()),
                ),
              ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _scan,
        icon: const Icon(Icons.camera_alt_rounded),
        label: const Text('Scan'),
      ),
    );
  }
}

// Beta core build trigger

// Modular beta pipeline trigger

// Full fix batch build trigger

// Advanced integration build trigger

// Advanced scanner compile check

// Clean advanced service rebuild trigger

// Production hardening CI trigger
