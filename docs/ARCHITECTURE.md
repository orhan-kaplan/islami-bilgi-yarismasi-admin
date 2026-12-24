# Mimari Yapı (Architecture)

## Genel Bakış

Proje **standalone Flutter Web** uygulamasıdır. Düzenlenen içerik bellekte tutulur. Son düzenlemeler için tarayıcıda en fazla beş kaydın türü ve kimliği saklanır. İçeriği kaydetmek için iki yöntem vardır.

1. **Asset Server modu** (birincil): Yerel Dart HTTP server üzerinden dosya sistemi erişimi. Veriler otomatik yüklenir ve değişiklikler otomatik kaydedilir.
2. **ZIP modu** (fallback): İçerik ZIP/JSON dosyaları olarak import edilir, düzenlenir ve tekrar ZIP olarak export edilir.

```
Asset Server → Auto-Load → ContentState (Riverpod) → Auto-Save → Asset Server
ZIP/JSON → Parser → ContentState (Riverpod) → Serializer → ZIP
```

## Katmanlar

```
lib/
├── core/           ← Altyapı katmanı (sabitler, tema)
├── data/           ← Veri katmanı (modeller, servisler)
└── presentation/   ← Sunum katmanı (provider'lar, ekranlar, router)
```

### 1. Core Katmanı (`lib/core/`)

Uygulamanın temel altyapısını sağlar. Hiçbir katmana bağımlı değildir.

| Dizin | İçerik |
|-------|--------|
| `constants/` | Validasyon sabitleri (`ValidationRules`) ve asset server adresi (`AssetServerConfig` — `--dart-define=ASSET_SERVER_URL` ile değiştirilebilir, varsayılan `http://localhost:8080`) |
| `theme/` | Material 3 tema tanımı (light + dark) |
| `utils/` | Saf yardımcılar — `text_comparison.dart` (`TextMatch`, Türkçe harf katlaması, tekrar bulma; validator ve formlar paylaşır) |

### 2. Data Katmanı (`lib/data/`)

Veri modelleri ve iş mantığı servislerini barındırır.

| Dizin | İçerik |
|-------|--------|
| `models/` | İmmutable veri modelleri: `SeriesModel`, `BookModel`, `LevelModel`, `QuestionModel`, `RewardModel`, `HadithModel`, `ContentState` |
| `services/` | Stateless servisler: `JsonParser`, `JsonSerializer`, `ContentValidator`, `GameConfigValidator`, `FeedbackValidator`, `ZipImporter`, `ZipExporter`, `SearchEngine`, `BulkImporter`, `AssetServerClient`, `AssetPathUtils`, `AssetReferenceDetector`, `UploadValidator`, `DevicePreviewService`, `ContentFileMapping`, `SaveGating`, `AudioPlayback`, `downloadFile` |

### 3. Presentation Katmanı (`lib/presentation/`)

Kullanıcı arayüzü, state yönetimi ve navigasyon.

| Dizin | İçerik |
|-------|--------|
| `providers/` | Riverpod provider tanımları: `content_providers.dart`, `validation_providers.dart`, `dashboard_providers.dart`, `history_providers.dart`, `search_providers.dart`, `asset_server_providers.dart`, `connectivity_providers.dart`, `auto_load_providers.dart`, `auto_save_providers.dart`, `file_versions_provider.dart`, `reconnect_gate_provider.dart`, `save_failure_providers.dart`, `id_counters_sync_providers.dart`, `asset_list_providers.dart`, `asset_providers.dart`, `feedback_content_providers.dart`, `feedback_auto_save_providers.dart`, `game_config_providers.dart`, `game_config_auto_save_providers.dart`, `changelog_provider.dart`, `duplicate_check_provider.dart` |
| `screens/` | Ekran widget'ları (özellik bazlı alt dizinler): `dashboard/`, `explorer/`, `rewards/`, `hadiths/`, `assets/`, `feedback/`, `game_config/`, `validation/` |
| `widgets/` | Paylaşılan widget'lar: `tree/`, `forms/` (InlineImagePicker dahil), `preview/` (telefon mockup içinde dashboard/hadis/ödül/soru/geri bildirim önizlemeleri), `shared/`, `shortcuts/` |
| `router/` | `go_router` yapılandırması ve `AppShell` (NavigationRail) |

## Bağımlılık Yönü

```
core ← data ← presentation
```

- `core` hiçbir katmana bağımlı değildir
- `data` yalnızca `core`'a bağımlıdır
- `presentation` hem `core` hem `data`'ya bağımlıdır

## Veri Akışı

### Import Akışı (ZIP — Fallback)
```
1. Kullanıcı ZIP veya JSON dosyaları seçer (file_picker)
2. ZipImporter → ZIP'i açar, dosyaları normalize eder
3. JsonParser → Her JSON dosyasını ilgili modele parse eder
4. hasBlockingErrors() → ERROR seviyesinde import issue varsa hiçbir şey
   uygulanmaz (yarım parse edilmiş state diske yazılıyordu). WARNING bloklamaz
5. isDirtyProvider true ise → onay dialogu; kullanıcı iptal ederse akış durur
   (import mevcut state'i ezer ve undo geçmişini de siler, geri dönüşü yok)
6. mergeImportedSlices() → yalnızca gerçekten gelen dosyaların dilimleri
   uygulanır; verilmeyen dosyalar mevcut state'ten korunur
7. Bağlıyken ID’si eksik sorular için tek aralık rezerve edilir. Rezervasyon başarılıysa
   ContentNotifier.importContent() bu aralığı kullanır. Çevrimdışıyken yerel sayaçlar kullanılır.
8. savedBaselineProvider → Birleştirilmiş ham içerik yalnızca çevrimdışıyken baseline olur
9. HistoryNotifier.clear() ve RecentEdits.clear() → Undo/redo geçmişi ve son düzenlemeler temizlenir
10. queueAllFiles() → Dolu içerik dosyaları kayıt kuyruğuna eklenir
```

### Auto-Load Akışı (Asset Server — Birincil)
```
1. Uygulama başlar → serverConnectivityProvider health check yapar
2. Server bağlantısı kurulur → autoLoadProvider tetiklenir
3. GET /api/health → Server durumu doğrulanır
4. GET /api/files/data/series.json, books.json, rewards.json, hadiths.json → Fetch
   (+ opsiyonel data/id_counters.json; 404 ise sayaçlar içerikteki ID'lerden türetilir ve auto-save dosyayı yazar;
   bağlıyken `ServerIdCountersSync` sunucu sayaçlarını ETag ile okuyup birleştirir)
5. GET /api/list/data/content → Content dosyaları listelenir
6. GET /api/files/data/content/{file} → Her content dosyası fetch edilir
7. JsonParser → Tüm veriler parse edilir
8. ID’si eksik sorular için önce sunucuda tek aralık rezerve edilir. Rezervasyon başarısızsa yükleme durur.
   fileVersionsProvider dosya sürümlerini saklar. ContentNotifier.importContent() rezerve edilen ID’leri atar.
9. savedBaselineProvider → Yüklenen (ham) state baseline olarak kaydedilir; ID atanan dosyalar
   baseline'dan farklı kalır ve AutoSaveController dinlemeye başlarken bunları diske yazar
10. HistoryNotifier.clear() → Undo/redo geçmişi temizlenir
```

### Auto-Save Akışı (Asset Server)
```
1. Kullanıcı içerik düzenler → contentStateProvider değişir
2. AutoSaveController değişikliği algılar → getChangedFiles() ile etkilenen dosyalar belirlenir
3. Her dosya için 2 saniyelik debounce timer başlar
4. Bağlantı ve reconnectGateProvider kayda izin veriyorsa → isSaveAllowedForFile() ile validasyon kontrolü
5. Doğrulamadan geçen içerik dosya başına sırayla yazılır. Sunucudan okunan dosyada PUT + If-Match,
   yokluğu bilinen dosyada POST kullanılır. Hiç okunmamış dosya da POST ile yazılır, 409 gelirse karar yazara bırakılır.
   Koşulsuz PUT yalnızca onaylanmış ZIP/JSON import'unun dosyalarında kullanılır.
   Yeni bir kitap veya içerik bağlantısı için önce güncel içerik dosyası sunucuda doğrulanır, ardından books.json yazılır.
6. Başarılı kayıt → `mergeSavedFileIntoBaseline()` ile yalnızca o dosyanın dilimi `savedBaselineProvider`'a işlenir
7. Diğer dosyalarda kayıt edilmemiş değişiklik varsa `isDirtyProvider` true kalır
8. Başarısız kayıt → dosya bekleyen/bloklu kalır, son hata (durum + mesaj) `saveFailuresProvider`'a yazılır ve
   AppShell'deki kırmızı noktanın tooltip'inde gösterilir; 403/409/412/415 yeni bir düzenleme ya da manuel kayıt olmadan tekrar denenmez
9. Sunucuda bilinen içerik dosyası ancak sunucudaki books.json artık onu göstermiyorsa DELETE + If-Match ile silinir
```

İçerik, feedback ve oyun ayarları yeniden bağlantıda kullanıcı seçimini birlikte bekler. "Dismiss" sonrasında otomatik kayıt, kullanıcı sunucuya elle kayıt başlatana kadar duraklar. [Yeniden bağlantı seçenekleri](SCREENS.md#yeniden-bağlantı)

### ID Rezervasyonu (bağlıyken)
```
1. Yeni seri/kitap/level/soru ID'si gerektiğinde ServerIdCountersSync.reserveIds(IdKind, count)
2. Sunucu sayaçları (en fazla 10 sn eski olmayan) okunup yerel sayaçlarla max-merge edilir
3. Yükseltilmiş sayaçlar PUT + If-Match (dosya yoksa POST) ile yazılır; 412/409 → yeniden oku, sonraki aralığı dene
4. Yazma başarılıysa ContentNotifier.acceptReservedIds → add* o ID'yi sayacın altında olsa da kabul eder
Bağlı değilken (ZIP modu) yerel sayaçlar kullanılır.
```

### Export Akışı (ZIP — Fallback)
```
1. Kullanıcı "Export ZIP" butonuna tıklar (veya Ctrl/Cmd+E; Ctrl/Cmd+S yalnızca
   sunucu bağlı değilken export eder, bağlıyken pending save'leri flush eder)
2. ZipExporter → ContentValidator.validateAll() çalıştırır
3. Error varsa → ValidationBlockedExportException fırlatılır
4. Error yoksa → JsonSerializer ile tüm modeller JSON'a dönüştürülür
5. Archive paketi ile ZIP oluşturulur
6. downloadFile() → Tarayıcı indirme tetiklenir
7. savedBaselineProvider → Export edilen state yalnızca sunucu bağlı DEĞİLKEN baseline olur (ZIP indirmesi sunucuya yazmaz; Ctrl/Cmd+E ve dashboard butonu aynı `exportZipDownload` yardımcısını kullanır)
   feedback.json / game_config.json yalnızca yüklenmişse ZIP'e girer
```

### State Yönetimi Akışı
```
1. Widget: ConsumerWidget veya ConsumerStatefulWidget
2. ref.watch(contentStateProvider) → Tüm içerik state'i
3. Derived provider'lar (allSeriesProvider, validationResultsProvider, vb.)
4. CRUD işlemleri → ContentNotifier metotları → state güncellenir
5. Tüm dinleyen widget'lar otomatik rebuild olur
```

## Teknoloji Kararları

| Karar | Neden |
|-------|-------|
| **Flutter Web** | Ana uygulama Flutter olduğu için aynı dil ve model paylaşımı |
| **Riverpod** | Compile-time güvenlik, derived provider'lar ile reaktif validasyon |
| **go_router** | StatefulShellRoute ile NavigationRail entegrasyonu |
| **archive** | Dart-native ZIP encode/decode, web uyumlu |
| **file_picker** | Tarayıcıda dosya seçimi (ZIP + JSON + asset dosyaları) |
| **http** | AssetServerClient için HTTP istekleri |
| **lottie** | Lottie animasyon önizleme (Assets sayfası) |
| **web** | Tarayıcı API'lerine erişim (Blob, URL, anchor download, audio playback) |
| **shelf (server)** | Hafif Dart HTTP server, middleware pipeline desteği |
| **In-memory state** | Backend gerektirmez, offline çalışır, basit mimari |

## Asset Server (`server/` paketi)

Admin tool ile aynı workspace'te bulunan bağımsız Dart paketi. `assets/` dizinine REST API erişimi sağlar.

```
server/
├── bin/server.dart          ← Giriş noktası (--port, --assets-root args)
├── lib/
│   ├── asset_server.dart    ← Barrel export
│   └── src/
│       ├── server_app.dart  ← Pipeline: CORS → Path Security → Extension Guard → Router
│       ├── handlers/        ← health, file, list, folder, code_references, pubspec_sync, preview endpoint'leri
│       ├── middleware/      ← cors, path_security, extension_guard
│       ├── models/          ← preview_data.dart (PreviewData payload)
│       └── utils/           ← mime_types
├── test/                    ← Unit + property-based testler
└── pubspec.yaml
```

### Başlatma
```bash
cd server && dart run bin/server.dart --assets-root ../assets
```

### ETag ve Koşullu Yazma

ETag `"<boyut>-<mtime µs hex>-<yazma sayısı>"` biçimindedir ve dosya okunmadan `stat`'tan üretilir; yazma sayısı bu sunucu sürecinin o yola yaptığı yazma adedidir (mtime çözünürlüğü kaba dosya sistemlerinde aynı boyutlu iki yazma aynı etiketi paylaşmasın diye). `GET` 304'ü gövdeyi okumadan yanıtlar. Admin aracı sunucudan yüklenen içerik, feedback, oyun ayarları ve ID sayaçlarını güncellerken `If-Match` kullanır. CORS ara katmanı `If-Match` / `If-None-Match` istek başlıklarına izin verir ve `ETag`'i tarayıcı koduna açar; origin/host koruması değişmemiştir. Yol ara katmanı `validatePathAsync` kullanır (kurallar `validatePath` ile aynı, senkron IO olay döngüsünü bloklamaz); `%zz` gibi decode edilemeyen kaçışlar artık reddedilir.

### Endpoint'ler
| Method | Path | Açıklama |
|--------|------|----------|
| GET | `/api/health` | Server durumu |
| GET | `/api/files/{path}` | Dosya oku; `ETag` döner, `If-None-Match` eşleşirse gövde okunmadan `304` |
| PUT | `/api/files/{path}` | Dosya üzerine yaz — atomik: önce aynı dizinde geçici dosyaya yazılır, sonra hedefin üzerine `rename` edilir; yarıda kesilen yazma kesik JSON bırakmaz (POST ve `/api/sync-pubspec` de aynı yolu kullanır). `If-Match` başlığı yol kilidinin içinde denetlenir; uyuşmazlık, zayıf etiket (`W/`) ya da dosyanın yokluğu `412`, başlık yoksa koşulsuz yazar. Yanıt yeni `ETag`'i taşır |
| POST | `/api/files/{path}` | Yeni dosya oluştur; yanıt `ETag` taşır |
| DELETE | `/api/files/{path}` | Dosya yoksa 404 döner. Mevcut dosyada `If-Match` uyuşmazsa 412 döner |
| GET | `/api/list/{path}` | Dizin listele |
| POST | `/api/folders/{path}` | Klasör oluştur |
| GET | `/api/code-references/{path}` | Mobil app'in `lib/**/*.dart` ve `pubspec.yaml` dosyalarında `{path}` asset'ini kullanan satırlar (`{"references": [{"file", "line"}]}`); salt okunur arama, asset silme koruması kullanır; taranan dosya satırları yola göre önbelleğe alınır, dosyanın mtime'ı veya boyutu değişince yeniden okunur |
| POST | `/api/sync-pubspec` | Mobil app'in `pubspec.yaml`'ını her `images/` alt dizinini kaydedecek şekilde yeniden yazar (klasör oluşturulduğunda admin tetikler) |
| POST | `/api/preview` | Admin'den cihaz önizleme payload'ı (`PreviewData`) gönderir; gövde en fazla 256 KB, aşılırsa `413` |
| GET | `/api/preview` | Mobil app (debug/profile'da, 3sn'de bir) bekleyen önizlemeyi çeker |

## Giriş Noktası (`main.dart`)

```dart
main() → runApp(ProviderScope(child: AdminApp()))

AdminApp → MaterialApp.router(
  routerConfig: ref.watch(routerProvider),
  theme: adminTheme,
  darkTheme: adminDarkTheme,
)
// Eager initialization:
ref.watch(serverConnectivityProvider)  // Health polling başlatır
ref.watch(autoLoadProvider)            // Auto-load tetikler
ref.watch(autoSaveControllerProvider)  // Content auto-save dinlemeye başlar
ref.watch(feedbackAutoSaveProvider)    // Feedback auto-save dinlemeye başlar
ref.watch(gameConfigAutoSaveProvider)  // game_config.json auto-save dinlemeye başlar
```

- `ProviderScope` tüm Riverpod provider'ları sarar
- `routerProvider` go_router instance'ını sağlar
- Uygulama başladığında connectivity check yapılır
- Server bağlıysa → auto-load ile veriler otomatik yüklenir
- Auto-save provider'ları lazy'dir; `AdminApp` onları `watch` etmezse içerik değişikliklerine abone olmaz
- Server bağlı değilse → kullanıcı ZIP import yapabilir
