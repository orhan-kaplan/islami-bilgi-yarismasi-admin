# Riverpod Provider'lar (State Management)

## Genel Yaklaşım

- **flutter_riverpod 2.6.1** kullanılır
- İçerik state'i tek bir `StateNotifierProvider` (`contentStateProvider`) üzerinden yönetilir; feedback, game-config, history, auto-save/auto-load ve connectivity gibi bağımsız kanalların da kendi `StateNotifierProvider`'ları vardır — "tüm mutable state tek notifier'da" değil, her biri kendi state dilimini yönetir
- Derived `Provider`'lar ile hesaplanmış değerler reaktif olarak türetilir
- `autoDispose` kullanılmaz — tüm state uygulama boyunca bellekte kalır
- `family` parametrik derived provider'lar için kullanılır

## Provider Dosyaları

```
lib/presentation/providers/
├── content_providers.dart      ← Core state + derived content providers
├── history_providers.dart      ← Undo/redo, saved baseline, dirty state
├── search_providers.dart       ← Arama query, sonuçlar, focus node
├── validation_providers.dart   ← Validasyon sonuçları + health score + missing asset check
├── dashboard_providers.dart    ← Aggregate sayılar
├── asset_server_providers.dart ← AssetServerClient instance
├── connectivity_providers.dart ← Server bağlantı durumu (polling)
├── auto_load_providers.dart    ← Startup auto-load yönetimi
├── feedback_content_providers.dart
├── feedback_auto_save_providers.dart
├── game_config_providers.dart
├── game_config_auto_save_providers.dart
├── auto_save_providers.dart    ← Debounced auto-save controller
├── file_versions_provider.dart ← Dosya sürümleri ve süren yazmalar
├── reconnect_gate_provider.dart ← Üç kayıt kanalının yeniden bağlantı kararı
├── save_failure_providers.dart ← Dosya başına son kayıt hatası (durum + mesaj)
├── id_counters_sync_providers.dart ← Sunucudaki id_counters.json ile birleştirme + ID rezervasyonu
├── asset_list_providers.dart   ← Asset dizin listeleme (assetListProvider)
├── asset_providers.dart        ← Ses oynatıcı (+ asset_list_providers'ı yeniden export eder)
├── changelog_provider.dart     ← Baseline ↔ mevcut state farkı (Changes dialogu)
└── duplicate_check_provider.dart ← Soru metni tekrar tespiti (form uyarı banner'ı)
```

## Bağımlılık Grafiği

```
contentStateProvider (StateNotifierProvider)
    ├── allSeriesProvider
    ├── booksForSeriesProvider(seriesId)
    ├── levelsForBookProvider(contentFile)
    ├── totalCountsProvider
    ├── isDirtyProvider (← savedBaselineProvider)
    ├── searchResultProvider (← debouncedSearchQueryProvider ← searchQueryProvider)
    ├── changelogProvider (← savedBaselineProvider)
    ├── duplicateCheckProvider(params)
    └── validationResultsProvider (← validationLivesProvider ← gameConfigProvider.quiz.lives)
            └── allValidationResultsProvider (← + missingAssetValidationProvider)
                    ├── validationErrorsProvider
                    ├── validationWarningsProvider
                    └── healthScoreProvider

historyProvider (StateNotifierProvider)
    ├── canUndoProvider
    └── canRedoProvider

savedBaselineProvider (StateProvider)
searchQueryProvider (StateProvider)
searchFocusNodeProvider (Provider)
jsonPreviewVisibleProvider (StateProvider)

autoSaveControllerProvider + feedbackAutoSaveProvider + gameConfigAutoSaveProvider
    └── hasSaveErrorProvider   ← üç kanalın hepsini birden dinler

(Bağımsız)
└── routerProvider
```

## Provider Detayları

### Core State Provider

#### `contentStateProvider`
- **Tip**: `StateNotifierProvider<ContentNotifier, ContentState>`
- **Dosya**: `content_providers.dart`
- **Açıklama**: Tüm içeriğin tek kaynağı. CRUD işlemleri `ContentNotifier` üzerinden yapılır.

**ContentNotifier Metotları:**

| Kategori | Metot | Açıklama |
|----------|-------|----------|
| Import | `importContent(ContentState, {int? firstNewQuestionId})` | Tüm state'i değiştirir; ID'si olmayan sorulara sayacın üstünden ID verir (dosya adı sırasıyla). `firstNewQuestionId` sunucuda rezerve edilmiş bir aralığın ilkidir (bkz. `ServerIdCountersSync`): numaralama oradan başlar, sayaç daha yüksekse sayaçtan. Çağıran parse edilmiş ham state'i baseline yapar, böylece numaralanan dosyalar kaydedilmemiş görünür ve auto-save ID'leri diske yazar |
| Series | `addSeries(SeriesModel)` → `int` | Yeni seri ekler ve kaydedildiği ID'yi döndürür (çağıran bu ID'ye gider). Model ID'si kullanımda değilse ve ya verilmiş en yüksek ID'nin üstündeyse ya da `acceptReservedIds` ile rezerve edildiyse korunur; aksi halde `nextSeriesId` atanır (form açıldıktan sonra sayaç yükselmiş, başka sekme aynı ID'yi vermiş olabilir) |
| Series | `updateSeries(SeriesModel)` | Seriyi günceller |
| Series | `deleteSeries(int)` → `bool` | Siler (kitabı varsa bloklanır) |
| Series | `reorderSeries(List<int>)` | Sıralama günceller |
| Book | `addBook(BookModel)` → `int` | Yeni kitap ekler; ID kuralı `addSeries` ile aynıdır. ID değişirse ve `content_file` hâlâ `book_<id>.json` varsayılanıysa (ya da dosyayı başka bir kitap kullanıyorsa) dosya `book_<yeni id>.json` olur |
| Book | `updateBook(BookModel)` | Kitabı günceller |
| Book | `deleteBook(int)` → `bool` | Siler (level'ı varsa **veya** bir ödül onu açıyorsa bloklanır) |
| Book | `reorderBooks(int, List<int>)` | Seri içi sıralama |
| Level | `addLevel(String, LevelModel)` → `int` | Yeni level ekler; level ID'leri tüm kitaplarda tekil olduğundan herhangi bir dosyada kullanımdaki ID değiştirilir (kural `addSeries` ile aynı) |
| Level | `updateLevel(String, LevelModel)` | Level'ı günceller |
| Level | `deleteLevel(String, int)` | Level ve sorularını siler, kalanları 1..N yeniden numaralar (`level_order` boşluğu error olur ve dosyanın kaydını bloklardı) |
| Level | `reorderLevels(String, List<int>)` | Level sıralaması |
| Question | `addQuestions(String, int, List<QuestionModel>)` → `List<int>` | Soruları tek state güncellemesinde ekler ve ID listesini döndürür. Liste boşsa, içerik dosyası veya bölüm yoksa işlem yapmadan boş liste döner |
| Question | `addQuestion(String, int, QuestionModel)` → `int?` | Yeni soru ekler ve ID'sini döndürür (content dosyası veya bölüm yoksa `null`). Taşıdığı ID yalnızca `acceptReservedIds` ile rezerve edilmişse ve kullanımda değilse korunur; aksi halde taze `nextQuestionId` atanır (eski bir export'tan yapıştırılan ID silinmiş bir soruya ait olabilir) |
| Question | `updateQuestion(String, int, int, QuestionModel)` | Soruyu günceller; slot mevcut ID'sini korur (formlar ID'siz model üretir) |
| Question | `deleteQuestion(String, int, int)` | Soruyu siler |
| Reward | `addReward(RewardModel)` | Yeni ödül ekler |
| Reward | `updateReward(int, RewardModel)` | Ödülü günceller |
| Reward | `deleteReward(int)` | Ödülü siler |
| Hadith | `addHadith(HadithModel)` | Yeni hadis ekler |
| Hadith | `updateHadith(int, HadithModel)` | Hadisi günceller |
| Hadith | `deleteHadith(int)` | Hadisi siler |
| Auto-ID | `nextSeriesId` → `int` | Şimdiye kadar verilmiş en yüksek seri ID + 1 |
| Auto-ID | `nextBookId` → `int` | Şimdiye kadar verilmiş en yüksek kitap ID + 1 |
| Auto-ID | `nextLevelId` → `int` | Şimdiye kadar verilmiş en yüksek level ID + 1 |
| Auto-ID | `nextQuestionId` → `int` | Şimdiye kadar verilmiş en yüksek soru ID + 1 |
| Auto-ID | `nextIdFor(IdKind)` → `int` | Verilen varlık türü için aynı kural (`next*Id`'lerin türden bağımsız hali) |
| Rezervasyon | `acceptReservedIds(IdKind, int first, [int count = 1])` | `first`..`first+count-1` ID'lerini bu oturum için rezerve edilmiş kaydeder ve sayacı en sonuncuya yükseltir; `add*` bu ID'leri sayacın altında kalsalar da kabul eder (rezervasyon tüketilir). Sunucu tarafı rezervasyonu `ServerIdCountersSync` yapar |
| Rezervasyon | `isIdInUse(IdKind, int)` → `bool` | Bu ID'li bir öğe state'te var mı |
| Rezervasyon | `holdsReservation(IdKind, int)` → `bool` | ID bu oturum için rezerve edilmiş ve henüz commit edilmemiş mi |
| Yerel ID | `hasLocalIds`, `forgetLocalIds([ContentState])` | Rezervasyonsuz verilmiş ID'leri izler. Sunucudan yükleme ve sayaç kaydı listeyi temizler, import yalnızca kendi getirdiği ID'leri çıkarır |
| Yerel ID | `planLocalIds(IdCounters)`, `settleLocalIds(moves)` | Sunucunun kullandığı yerel ID'lere yenilerini seçer ve uygular: `series_id`, `book_id`, `unlock_book_id` ve `book_<id>.json` adı birlikte değişir |
| Yardımcı | `missingQuestionIdCount(ContentState)` (static) → `int` | ID'si olmayan soru sayısı (`importContent`'in numaralayacağı kadar; import öncesi aralık rezervasyonu için) |

`state` setter'ı override edilmiştir: her atamada `idCounters`, önceki sayaçların altına asla düşmeyecek biçimde korunur; `importContent` ve `add*`/`update*` işlemleri yeni ID'leri artımlı (`O(1)`) olarak sayaca işler (ilgisiz metin düzenlemelerinde tüm soru ağacı taranmaz). Sayaçlar yalnızca artar — silinen ya da undo ile geri alınan bir öğenin ID'si bir daha verilmez (ID tekrar verilirse mobil uygulama eski öğenin ilerlemesini/öğrendiklerini yenisine bağlardı). Sayaç değişince `getChangedFiles` `data/id_counters.json`'ı da kaydedilecekler arasına koyar.

---

### Derived Content Provider'ları

#### `allSeriesProvider`
- **Tip**: `Provider<List<SeriesModel>>`
- **Dosya**: `content_providers.dart`
- **Bağımlılık**: `contentStateProvider`
- **Açıklama**: Tüm serileri `sortOrder`'a göre sıralı döndürür. Tüm state yerine yalnızca `select((s) => s.series)` dilimini izler

#### `booksForSeriesProvider`
- **Tip**: `Provider.family<List<BookModel>, int>`
- **Dosya**: `content_providers.dart`
- **Parametre**: `seriesId`
- **Bağımlılık**: `contentStateProvider`
- **Açıklama**: Belirli bir seriye ait kitapları `bookOrder`'a göre sıralı döndürür. Yalnızca o serinin kitaplarını `select` eder (eleman eleman karşılaştırılan `_ItemsKey` ile); başka bir yerdeki düzenleme ağacı yeniden kurmaz

#### `levelsForBookProvider`
- **Tip**: `Provider.family<List<LevelModel>, String>`
- **Dosya**: `content_providers.dart`
- **Parametre**: `contentFile` (dosya adı)
- **Bağımlılık**: `contentStateProvider`
- **Açıklama**: Belirli bir content file'daki level'ları `levelOrder`'a göre sıralı döndürür. Yalnızca `contentFiles[contentFile]` dilimini `select` eder; her düzenlemede tüm içerik ağacının yeniden kurulması engellenir

---

### Validasyon Provider'ları

#### `validationResultsProvider`
- **Tip**: `Provider<List<ValidationIssue>>`
- **Dosya**: `validation_providers.dart`
- **Bağımlılık**: `contentStateProvider`, `validationLivesProvider`
- **Açıklama**: `ContentValidator().validateAll(state, lives: lives)` çalıştırır, tüm issue'ları döndürür. `lives` yalnızca "Level shorter than lives" (11.7) uyarısı içindir; `validationLivesProvider` yalnızca `quiz.lives`'ı taşıdığı için ilgisiz game config düzenlemeleri validator'ı yeniden çalıştırmaz. Kural yalnızca uyarı ürettiğinden `lives` değişimi content dosyalarının kaydedilebilirliğini değiştirmez, ama içerik health score'unu değiştirebilir

#### `validationLivesProvider` / `livesFieldEditingProvider`
- **Tip**: `StateNotifierProvider<ValidationLives, int>` / `StateProvider<bool>`
- **Dosya**: `validation_providers.dart`
- **Açıklama**: `validationLivesProvider`, validator'ın gördüğü `quiz.lives` değeridir. `gameConfigProvider`'ı anında izler (yükleme, import, undo) — Game Config ekranındaki Lives alanı odaktayken hariç: `livesFieldEditingProvider` `true` iken değer güncellenmez, odak kaybolunca (blur) güncellenir. Böylece "345" yazarken tam içerik validator'ı "3", "34" ve "345" için çalışmaz. Alan her tuş vuruşunda config'e yazmaya devam eder; auto-save ve Ctrl/Cmd+S doğru değeri görür

#### `validationErrorsProvider`
- **Tip**: `Provider<List<ValidationIssue>>`
- **Dosya**: `validation_providers.dart`
- **Bağımlılık**: `allValidationResultsProvider` (senkron `validationResultsProvider` + async `missingAssetValidationProvider`'ın birleşimi — bkz. aşağıdaki "Missing Asset Validation Provider" bölümü)
- **Açıklama**: Sadece `ValidationSeverity.error` olanları filtreler

#### `validationWarningsProvider`
- **Tip**: `Provider<List<ValidationIssue>>`
- **Dosya**: `validation_providers.dart`
- **Bağımlılık**: `allValidationResultsProvider`
- **Açıklama**: Sadece `ValidationSeverity.warning` olanları filtreler (eksik asset uyarıları dahil)

#### `healthScoreProvider`
- **Tip**: `Provider<double>`
- **Dosya**: `validation_providers.dart`
- **Bağımlılık**: `allValidationResultsProvider`
- **Açıklama**: `max(0, 100 - (errorCount * 10 + warningCount * 2))` formülü ile 0–100 arası skor; eksik asset uyarıları da hesaba katılır

---

### Dashboard Provider'ları

#### `lastServerSaveProvider` ve `lastFullValidationProvider`

- `lastServerSaveProvider` (`StateProvider<DateTime?>`) içerik, feedback ve oyun ayarlarının başarılı sunucu kayıtlarını uygulama açılışından itibaren izler. İlk yükleme kayıt sayılmaz.
- `lastFullValidationProvider` (`Provider<DateTime?>`) güncel doğrulama sonuçları hesaplandığında zamanı verir. Görsel denetimi sürüyor, atlanmış veya eksikse `null` döner. Her iki zaman bilgisi de oturum sonunda silinir.

#### `recentEditsProvider`

`screens/explorer/recent_edits.dart` içindeki `StateNotifierProvider<RecentEdits, List<ExplorerRecordKey>>` uygulama açılışından itibaren geçmişe yansıyan değişiklikleri izler. En son düzenlenen beş farklı kaydın yalnızca türü ve kalıcı ID'si aynı origin'in `localStorage` alanına (`iby.admin.recent.v1`) yazılır. Depolama kullanılamıyorsa liste bellekte tutulur. Başarılı Dashboard importu listeyi temizler. `explorerRecords` silinmiş veya kimliği belirsiz kayıtları atlar ve soru indeksini güncel içerikten bulur.

#### `totalCountsProvider`
- **Tip**: `Provider<Map<String, int>>`
- **Dosya**: `dashboard_providers.dart`
- **Bağımlılık**: `contentStateProvider`
- **Döndürdüğü**: `{'series': n, 'books': n, 'levels': n, 'questions': n}`

#### `zipExporterProvider`
- **Tip**: `Provider<ZipExporter>`
- **Dosya**: `dashboard_providers.dart`
- **Açıklama**: `ZipExporter` instance'ı. Dashboard'ın export butonu bunu doğrudan `ZipExporter()` yerine buradan okur — tek seam, hata yolunu test edilebilir kılar.

---

### Router Provider

#### `routerProvider`
- **Tip**: `Provider<GoRouter>`
- **Dosya**: `router/app_router.dart`
- **Bağımlılık**: Yok
- **Açıklama**: `GoRouter` instance'ı, `StatefulShellRoute` ile 8 branch tanımlar (Dashboard, Explorer, Rewards, Hadiths, Assets, Feedback, Oyun, Validation)

## Kullanım Kalıpları

### Veri Okuma (Widget'ta)
```dart
class MyScreen extends ConsumerWidget {
  Widget build(BuildContext context, WidgetRef ref) {
    final series = ref.watch(allSeriesProvider);
    return ListView.builder(
      itemCount: series.length,
      itemBuilder: (_, i) => Text(series[i].name),
    );
  }
}
```

### CRUD İşlemi
```dart
// Yeni seri ekleme
final notifier = ref.read(contentStateProvider.notifier);
final newId = notifier.addSeries(SeriesModel(id: notifier.nextSeriesId, name: 'Yeni Seri', ...));
// newId: gerçekte kaydedilen ID (gerekirse değiştirilmiş olabilir)
```

### Parametrik Provider Kullanımı
```dart
// Belirli bir serinin kitaplarını getir
final books = ref.watch(booksForSeriesProvider(seriesId));
```

---

## History & Dirty State Provider'ları

### `historyProvider`
- **Tip**: `StateNotifierProvider<HistoryNotifier, HistoryState>`
- **Dosya**: `history_providers.dart`
- **Açıklama**: Undo/redo stack'lerini yönetir. Maksimum 50 state snapshot tutar.

**HistoryNotifier Metotları:**

| Metot | Açıklama |
|-------|----------|
| `pushState(ContentState)` | Mevcut state'i undo stack'e ekler, redo stack'i temizler |
| `undo(ContentState)` → `ContentState?` | Undo stack'ten geri alır, mevcut state'i redo'ya ekler |
| `redo(ContentState)` → `ContentState?` | Redo stack'ten ileri alır, mevcut state'i undo'ya ekler |
| `clear()` | Her iki stack'i temizler (import sonrası) |

### `canUndoProvider`
- **Tip**: `Provider<bool>`
- **Bağımlılık**: `historyProvider`
- **Açıklama**: Undo stack boş değilse `true`

### `canRedoProvider`
- **Tip**: `Provider<bool>`
- **Bağımlılık**: `historyProvider`
- **Açıklama**: Redo stack boş değilse `true`

### `savedBaselineProvider`
- **Tip**: `StateProvider<ContentState?>`
- **Dosya**: `history_providers.dart`
- **Açıklama**: Sunucudan yüklenen ham içeriği veya çevrimdışı import/export sonucunu dirty karşılaştırmasında kullanır. Kitap yayını için sunucunun doğruladığı içerik ayrıca izlenir. Auto-save tüm state'i değil, kaydedilen dosyanın dilimini `mergeSavedFileIntoBaseline` ile işler.

### `isDirtyProvider`
- **Tip**: `Provider<bool>`
- **Bağımlılık**: `contentStateProvider`, `savedBaselineProvider`
- **Açıklama**: `current != baseline` ise `true`. Baseline null ise `false`.

### `jsonPreviewVisibleProvider`
- **Tip**: `StateProvider<bool>`
- **Dosya**: `history_providers.dart`
- **Açıklama**: JSON preview panelinin görünürlük durumu.

---

## Search Provider'ları

### `searchQueryProvider`
- **Tip**: `StateProvider<String>`
- **Dosya**: `search_providers.dart`
- **Açıklama**: Kullanıcının girdiği arama metni.

### `debouncedSearchQueryProvider`
- **Tip**: `StateNotifierProvider<DebouncedSearchQuery, String>`
- **Dosya**: `search_providers.dart`
- **Bağımlılık**: `searchQueryProvider`
- **Açıklama**: Sorguyu `trim()` eder ve yazma `searchDebounce` (200 ms) boyunca durunca yayar. Arama alanında Enter veya ↓ ile `submit` beklemeyi atlar. Sorgu temizlenince (boş) gecikmesiz `''` olur.

### `searchResultProvider`
- **Tip**: `Provider<SearchResult?>`
- **Bağımlılık**: `debouncedSearchQueryProvider`, `contentStateProvider`
- **Açıklama**: Debounce edilmiş sorgu boş değilse `SearchEngine.filter()` sonucunu döndürür, boşsa `null`.

### `searchFocusNodeProvider`
- **Tip**: `Provider<FocusNode>`
- **Dosya**: `search_providers.dart`
- **Açıklama**: Arama alanının FocusNode'u. Ctrl+F kısayolu ile focus verilir.

---

## Undo/Redo Kullanım Kalıbı

```dart
// Committed işlem öncesi history push
ref.read(historyProvider.notifier).pushState(ref.read(contentStateProvider));
ref.read(contentStateProvider.notifier).updateSeries(updatedSeries);

// Undo tetikleme
final restored = ref.read(historyProvider.notifier).undo(ref.read(contentStateProvider));
if (restored != null) {
  ref.read(contentStateProvider.notifier).importContent(restored);
}
```


---

## Asset Server Provider'ları

### `assetServerClientProvider`
- **Tip**: `Provider<AssetServerClient>`
- **Dosya**: `asset_server_providers.dart`
- **Açıklama**: `AssetServerClient` instance'ı (baseUrl: `http://localhost:8080`)

---

## Connectivity Provider'ları

### `serverConnectivityProvider`
- **Tip**: `StateNotifierProvider<ServerConnectivityNotifier, ServerConnectivity>`
- **Dosya**: `connectivity_providers.dart`
- **Açıklama**: `/api/health` endpoint'ini her 30 saniyede bir poll eder. `connected` veya `disconnected` durumu yayar.

### `isServerConnectedProvider`
- **Tip**: `Provider<bool>`
- **Dosya**: `connectivity_providers.dart`
- **Bağımlılık**: `serverConnectivityProvider`
- **Açıklama**: Server bağlıysa `true`

---

## Auto-Load Provider'ları

### `autoLoadProvider`
- **Tip**: `StateNotifierProvider<AutoLoadNotifier, AutoLoadStatus>`
- **Dosya**: `auto_load_providers.dart`
- **Bağımlılık**: `serverConnectivityProvider`, `assetServerClientProvider`, `contentStateProvider`, `savedBaselineProvider`, `historyProvider`, `fileVersionsProvider`, `serverIdCountersSyncProvider`
- **Açıklama**: İlk bağlantıda yerel oturum yoksa içeriği yükler (`idle` → `loading` → `loaded` / `failed`). Eksik soru ID’leri için önce sayaçları kullanılan ID’lerle birleştirir ve `reserveIds(IdKind.question, count: missing)` ile tek aralık ayırır. Rezervasyon başarısızsa yeni içerik ve sürümler uygulanmaz. Başarıda `importContent` bu aralığı kullanır. Ham içerik baseline olarak kalır, böylece numaralanan dosyalar kayda girer.

### `autoLoadCompleteProvider`
- **Tip**: `Provider<bool>`
- **Dosya**: `auto_load_providers.dart`
- **Bağımlılık**: `autoLoadProvider`
- **Açıklama**: Auto-load başarıyla tamamlandıysa `true`. Auto-save'i gate'lemek için kullanılır.

### `autoLoadErrorProvider`
- **Tip**: `StateProvider<AutoLoadFailure?>`
- **Dosya**: `auto_load_providers.dart`
- **Açıklama**: Son auto-load denemesinin hata detayını tutar (`serverReachable` + `message`), başarıda `null`. `serverReachable` ayrımı, banner'ın her hatayı "sunucu kapalı" diye göstermesini engeller — sorun sunucu değil okunan dosyalardan biri olabilir.

---

## Auto-Save Provider'ları

### `fileVersionsProvider`

`file_versions_provider.dart` içindeki `Provider<FileVersions>` her sekmede içerik, feedback ve oyun ayarları için dosya yoluna göre sürüm tutar.

- Sunucudan okunan dosya güncellenirken veya silinirken son başarılı okuma ya da yazmanın `ETag` değeri `If-Match` ile gönderilir. İzlenen dosyada etiket eksikse istemci işlemi 428 ile durdurur. 412 yanıtı yerel taslağı ve eski etiketi korur. Elle kayıt da aynı sürüm koşulunu kullanır.
- Yüklenen `data/content/` listesinde bulunmayan dosya veya GET ile 404 dönen feedback ve oyun ayarları POST ile oluşturulur. Yol arada alınmışsa 409 döner. Hiç okunmamış dosya da yalnızca POST ile yazılır, sunucuda varsa 409 döner ve dosya değişmez. 409 daha önce verilmiş import iznini de düşürür, sonraki elle kayıt sorar.
- `allowReplace(path, [etag])` hiç okunmamış bir dosyanın değiştirilmesine izin verir. "Replace Server Files" onayı yazarın gördüğü sürümün etiketini verir. Onaylanmış ZIP/JSON import'u (`queueAllFiles(imported: ...)`, feedback ve oyun ayarları dahil) etiketsizdir ve koşulsuz PUT ile yazılır. `mayHideUnread(path)` sunucuda okunmamış bir dosya olabileceğini bildirir; `unreadTargets` elle kayıttan önce bu dosyaları toplar.
- `track` süren yazmaları izler. Zorunlu yeniden yükleme GET öncesinde `drain()` ile bunları bekler. Başarılı kanal eski kuyruğunu, zamanlayıcılarını ve kayıt hatalarını temizler. Başarısız kanalda bekleyen düzenlemeler korunur.

### `reconnectGateProvider`

`reconnect_gate_provider.dart` içindeki `StateProvider<ReconnectGate>` içerik, feedback ve oyun ayarları için ortaktır. `deciding` ve `reloading` sırasında üç kanal da yeni yazma başlatmaz. "Save to Server" kaydı açıp bekleyenleri gönderir. "Dismiss" seçilirse veya yeniden yükleme eksik kalırsa durum `dismissed` olur. Sunucuya elle kayıt başlatılınca `open` durumuna dönülür. Kayıt öncesi denetim ve "Files Already on the Server" sorusu sırasında durum `deciding` olur, vazgeçilirse önceki durum geri gelir. `open` durumuna her dönüşte bekleyen dosyalar yeniden zamanlanır. Yeniden yükleme üç kanalda da başarılı olursa kayıt otomatik açılır ve bu sırada hazır kanallarda biriken değişiklikler yeniden zamanlanır.

### `autoSaveControllerProvider`
- **Tip**: `StateNotifierProvider<AutoSaveController, SaveStatus>`
- **Dosya**: `auto_save_providers.dart`
- **Bağımlılık**: `autoLoadCompleteProvider`, `isServerConnectedProvider`, `contentStateProvider`, `assetServerClientProvider`, `savedBaselineProvider`, `validationResultsProvider`, `serverIdCountersSyncProvider`, `saveFailuresProvider`, `autoLoadProvider`, `fileVersionsProvider`, `reconnectGateProvider`
- **Açıklama**: ContentState değişikliklerini dinler, per-file 2s debounce ile server'a kaydeder. Ayrıca `validationResultsProvider`'ı dinleyerek daha önce çapraz dosya validasyon hatası yüzünden bloklanmış (`_blockedFiles`) bir dosyanın hatası başka bir dosyadaki düzenlemeyle giderildiğinde otomatik olarak yeniden kuyruğa alır. Status: `idle`, `saving`, `saved`, `error`. `AdminApp` tarafından eager `watch` edilir; aksi halde notifier oluşmaz ve kayıt yapılmaz. Başarılı kayıt sonrası `savedBaselineProvider` yalnızca ilgili dosya dilimiyle güncellenir. Dinlemeye başladığı anda baseline'dan zaten farklı olan dosyaları da kuyruğa alır — bunlar hiçbir değişiklik olayı üretmez (ör. yüklemede `importContent`'in numaraladığı soru ID'leri). `feedbackAutoSaveProvider` ve `gameConfigAutoSaveProvider` da sürüm takibi (`_changeVersion`/`_savedVersion`) ve sıralı `_inFlightSave` kuyruğuyla çalışır; uçuş halindeki bir PUT sırasında gelen yeni düzenlemeleri düşürmez ve `AdminApp`'te eager initialize edilir. İkisi de yükleme tekrar "ready"ye girse bile dinleyicilerini yalnızca bir kez kurar (her reload'da ek bir dinleyici seti birikmez). `flushPendingSave` bekleyen değişiklik yoksa veya yazma başarılıysa `true` döndürür. Başarısız yeniden yükleme yüzünden yazılamayan bir taslak varsa hata kaydedip `false` döndürür.

**Dosya başına tek yazma.** Aynı yol için aynı anda iki PUT çalışmaz (`_inFlight`): uçuştaki bir yazma varken istenen kayıt onu bekler ve başladığı andaki en güncel state'i yazar; böylece son yazma her zaman son düzenlemeyi taşır ve baseline tamamlanma sırasına göre değil yazma sırasına göre birleşir. `data/id_counters.json` genel PUT yerine `ServerIdCountersSync.writeCounters()` ile yazılır (koşullu, sayaçları asla düşürmez).

**Kitap yayını.** `_serverState` yalnızca sunucudan yüklenen veya başarıyla yazılan içeriği izler. Çevrimdışı ZIP indirmesi `savedBaselineProvider` değerini güncelleyebilir ama `_serverState` değişmez. Yeni bir kitap ID’si ve `content_file` eşleşmesi için `books.json` kaydı, içerik dosyasının güncel ve geçerli hali sunucuda doğrulanana kadar bekler. Devam eden yüklemeden sonra son düzenlemeler tekrar kontrol edilir. Mevcut eşleşmelerde bölüm değişiklikleri tek başına katalog kaydını bekletmez.

**Silinen içerik dosyası.** Sunucunun doğruladığı `books.json` dosyaya artık başvurmuyorsa koşullu DELETE gönderilir. Yalnızca yerelde oluşturulup vazgeçilen taslak aynı adlı sunucu dosyasını silmez.

**`flushPendingSaves({allFiles})`** (Ctrl/Cmd+S ve reconnect dialogunun "Save to Server" butonu, `saveAllToServer` üzerinden) timer'ları iptal edip bekleyenleri hemen yazar; zaten uçuşta olan yazmaları da bekler ve `Future<bool>` döndürür: her şey sunucudaysa `true` (validasyonla bloklu ya da reddedilmiş dosya varsa, ya da bekleyen dosya varken bağlantı yoksa `false`). Manuel kayıt kalıcı reddedilmiş dosyaları da yeniden dener. **`queueAllFiles({imported})`** dolu tüm JSON yollarını hem bekleyenlere ekler hem debounce ile zamanlar (ZIP import yazılsın diye); henüz baseline yoksa boş state'i baseline yapar, böylece dosyalar yazılana kadar "unsaved", hepsi yazılınca temiz görünür.

**Hata nedenleri.** Başarısız her yazma için son hata (durum kodu + mesaj) `saveFailuresProvider`'a yazılır (bkz. aşağıdaki "Kayıt Hatası Provider'ı"). 403/409/412/415 tekrarlamanın düzeltemeyeceği durumlardır: bu dosya, başka bir dosyadaki ilgisiz bir düzenlemenin tetiklediği validasyon yeniden çalışmasıyla tekrar denenmez; yalnızca o dosyanın yeni bir düzenlemesi ya da manuel kayıt yeniden dener.

### `gameConfigProvider` / `gameConfigLoadProvider` / `gameConfigAutoSaveProvider`
- **Dosya**: `game_config_providers.dart`, `game_config_auto_save_providers.dart`
- **Açıklama**: `data/game_config.json` içeriğini ayrı yükler. Değişiklikten 2 saniye sonra koşullu PUT ile kaydeder. 404 durumunda varsayılan değerlerle başlar ve ilk kayıtta POST kullanır.

### `saveStatusProvider`
- **Tip**: `Provider<SaveStatus>`
- **Dosya**: `auto_save_providers.dart`
- **Bağımlılık**: `autoSaveControllerProvider`
- **Açıklama**: Mevcut kaydetme durumu

### `serverIdCountersSyncProvider`
- **Tip**: `Provider<ServerIdCountersSync>`
- **Dosya**: `id_counters_sync_providers.dart`
- **Açıklama**: Bellekteki ID sayaçlarını sunucudaki `data/id_counters.json` ile birleştirir, o dosyayı sayaçları asla düşürmeden yazar ve yeni ID'leri kullanılmadan önce sunucuda rezerve eder; iki sekme/oturum aynı ID'yi commit edemez. `AutoSaveController` oluşurken okur, böylece birleştirme ilk yazmayı beklemeden bağlanınca başlar.

  - **Birleştirme**: Sunucuya her bağlanışta (içerik varsa) sayaçlar alan bazında max ile birleştirilir (`mergeIdCounters`). Başarılı bir birleştirme `freshness` (10 sn) boyunca günceldir; eşzamanlı birleştirmeler tek bir GET'i paylaşır. Bağlantı kopunca GET'in sonucu bir sonraki bağlantıya sızmasın diye epoch artırılır, uçuştaki GET paylaşımı sıfırlanır ve ETag/zaman damgası unutulur.
  - **Koşullu yazma**: Son okumanın ETag'i `If-Match` ile gönderilir; son okuma 404 idiyse dosya POST ile oluşturulur (başka biri arada yarattıysa 409; koşulsuz PUT onun sayaçlarını ezerdi). 412 ya da 409 gelirse dosya yeniden okunur, max ile birleştirilir ve yazma tekrar denenir (en fazla 6 deneme, sonra `AssetServerException(412)`). Mevcut sayaç dosyasının ETag değeri eksikse yazma ve rezervasyon `IdCountersSyncException` ile durur. Sonraki deneme önce dosyayı yeniden okur.
  - `writeCounters()` → `Future<IdCounters>`: sayaçlar okunamıyorsa hiçbir şey yazmaz ve `IdCountersSyncException` fırlatır.
  - `reserveIds(IdKind kind, {int count = 1})` → ilk ID: ilgili sayacı son rezerve ID'ye yükseltip koşullu yazar; çakışmada yeniden okuyup sonraki boş aralığı dener. Yazma sürerken yerelde aynı aralıktan bir ID verildiyse (`isIdInUse`) bir sonraki aralığa geçer. Başarıda `ContentNotifier.acceptReservedIds` çağrılır. `reserveNextQuestionId` / `reserveNextLevelId` / `reserveNextBookId` / `reserveNextSeriesId` `reserveIds`'in tek ID'lik kısayollarıdır.
  - `settleLocalIds()` → `(moved, stale)`: `moved` numarası değişen kayıt sayısıdır, `stale` eski anlık görüntülerin (undo geçmişi) silinmesi gerektiğini bildirir; bağlantı yokken yerel sayaçtan verilmiş ID'leri kayıttan önce sunucuda kesinleştirir. Sunucu sayacına (içerik hiç yüklenmediyse sunucu dosyalarındaki en yüksek ID'lere de) eşit ya da ondan küçük olanlara yeni ID verir, tüm sayaçları tek koşullu yazmayla yükseltir. Çakışmayan ID'ler değişmez. `saveAllToServerWithFeedback` çağırır.
  - `refreshIfStale()`: son birleştirme 10 sn'den eskiyse sunucu sayaçlarını sessizce yeniler.

  Bağlıyken ID'ler kullanılmadan önce sunucuda rezerve edilir: oluşturma formları ilk ihtiyaçta (yükleme ya da kaydet) `claimCreateId` ile; soru oluşturma (`EditPanel`) tek ID; toplu ekleme (`ContentExplorerScreen`) tüm aralık; otomatik yükleme ve ZIP import (Dashboard) ID'siz sorular için bir aralık rezerve eder ve rezerve edemezse import'u yapmadan durur. Bağlı değilken (ZIP modu) yerel sayaçlar kullanılır; bu ID'ler sunucuya kaydedilmeden önce `settleLocalIds` ile kesinleşir.

---

## Asset List Provider

### `assetListProvider`
- **Tip**: `FutureProvider.family<List<FileEntry>, String>`
- **Dosya**: `asset_list_providers.dart` (önceden `asset_providers.dart`; orası geriye uyumluluk için `export` eder). Tarayıcıya özgü import içermez, bu yüzden validasyon provider'ları tarayıcı dışında da kullanılabilir
- **Parametre**: API_Path (dizin yolu, ör. `images`, `audio`, `icons`)
- **Bağımlılık**: `assetServerClientProvider`
- **Açıklama**: Server'dan dizin içeriğini listeler. Assets sayfasındaki tüm tab'lar tarafından kullanılır; tab'lar yükleme, yeniden adlandırma ve silme sonrası invalidate eder. `inline_image_picker` ve `lottie_picker_dialog` da yüklemeden sonra ilgili dizini invalidate eder. Eksik asset kontrolü de bu provider üzerinden listeler, bu yüzden uyarılar içerik düzenlemesi olmadan bu değişikliklerle yenilenir.

### `audioPlaybackProvider`
- **Tip**: `Provider<AudioPlayback>`
- **Dosya**: `asset_providers.dart`
- **Açıklama**: Ses önizlemesini çalan `WebAudioPlayback` (`HTMLAudioElement` sarmalayıcısı, `lib/data/services/audio_playback.dart`) instance'ı. Testlerin gerçek tarayıcı sesi olmadan oynatma durumunu doğrulayabilmesi için provider üzerinden verilir.

---

## Missing Asset Validation Provider

### `assetInspectionProvider`
- **Tip**: `FutureProvider<AssetInspection>`
- **Dosya**: `validation_providers.dart`
- **Bağımlılık**: `isServerConnectedProvider`, `contentStateProvider` (`select`), `feedbackContentProvider` (`select`), `assetListProvider`
- **Açıklama**: Server bağlıyken, `books.json`, `content/*.json`, `rewards.json` ve `feedback.json` (`titles[].profile_image`) içindeki tüm görsel referanslarının varlığını paralel dizin listeleme (`assetListProvider(dir)` üzerinden) ile kontrol eder. Yalnızca görsel yolu imzalarını izler. Önbellekteki 404 dışı hataları doğrudan sunucudan yeniden dener. `issues` eksik görseli kullanan her kaynak dosya için bir uyarı taşır. `uncheckedDirectories` listelenemeyen klasörleri sıralı döndürür. 404 alınan klasörler eksik sayılır.

### `missingAssetValidationProvider`
`FutureProvider<List<ValidationIssue>>` yalnızca `assetInspectionProvider` sonucunun `issues` alanını aktarır.

### `assetCheckNoticeProvider`
`Provider<AssetCheckNotice?>` bağlantı ve denetim sonuçlarından `offline`, `pending` veya `incomplete` bildirimi üretir. Denetim tamamlandığında değer `null` olur. `retryAssetChecks` hem `assetListProvider` hem de `assetInspectionProvider` verisini yeniler.

### `allValidationResultsProvider`
- **Tip**: `Provider<List<ValidationIssue>>`
- **Dosya**: `validation_providers.dart`
- **Bağımlılık**: `validationResultsProvider`, `missingAssetValidationProvider`
- **Açıklama**: Senkron validasyon + async missing asset kontrolünü birleştirir.


---

## Changelog / Duplicate Provider'ları

### `changelogProvider`
- **Tip**: `Provider<List<ChangeEntry>>`
- **Dosya**: `changelog_provider.dart`
- **Bağımlılık**: `savedBaselineProvider`, `contentStateProvider`
- **Açıklama**: Baseline ile mevcut state arasındaki farkı ekle/değiştir/sil olarak listeler. Explorer toolbar'ındaki "Changes" dialogu bunu gösterir.

### `duplicateCheckProvider`
- **Tip**: `Provider.family<List<String>, DuplicateCheckParams>`
- **Dosya**: `duplicate_check_provider.dart`
- **Parametre**: `DuplicateCheckParams` (soru metni + hariç tutulacak konum)
- **Bağımlılık**: `contentStateProvider`
- **Açıklama**: Aynı soru metninin başka nerelerde geçtiğini döndürür. `QuestionForm` bunu amber uyarı banner'ında gösterir; düzenlenen sorunun kendisi hariç tutulur.

---

## Kayıt Durumu Provider'ları

### `saveFailuresProvider`
- **Tip**: `StateProvider<Map<String, SaveFailure>>`
- **Dosya**: `save_failure_providers.dart`
- **Açıklama**: Her API yolu için son yazma hatası (`SaveFailure`: `statusCode?` + `message`); üç auto-save kanalı da yazar (feedback kanalı kaydı bekleten doğrulama hatalarını da yazar), yol başarıyla yazılınca veya ilgili kanal başarıyla yeniden yüklenince girdi silinir. Daha önce hata nedeni atılıyor ve yalnızca "Validation ekranına bak" ipucu veriliyordu. `AppShell`'in kırmızı noktasının tooltip'i ve `saveAllToServerWithFeedback` snackbar'ı `describeSaveFailures` ile her başarısız dosya için bir satır (`data/series.json: 403 ...`) gösterir; girdi yoksa eski genel ipucu kalır. `SaveFailure.isPermanent`: 403/409/412/415. Yardımcılar: `recordSaveFailure(ref, path, error)`, `clearSaveFailure(ref, path)`.

### `hasSaveErrorProvider`
- **Tip**: `Provider<bool>`
- **Dosya**: `auto_save_providers.dart`
- **Bağımlılık**: `saveStatusProvider`, `feedbackSaveStatusProvider`, `gameConfigSaveStatusProvider`
- **Açıklama**: Üç auto-save kanalından herhangi biri hata durumundaysa true. `AppShell` bunu kırmızı noktaya çevirir. Validasyonla bloklanan yazım yalnızca kendi status provider'ında görünür, o yüzden üç kanalın da burada listelenmesi şart — eksik bırakılan kanal, kullanıcı o ekrandan ayrılır ayrılmaz sessizce kaybolur.

### `feedbackSaveStatusProvider`
- **Tip**: `Provider<FeedbackSaveStatus>`
- **Dosya**: `feedback_auto_save_providers.dart`
- **Açıklama**: `feedback.json` kaydetme durumu. Doğrulama hatası varsa yazılmaz: durum `error` olur ve hatalar `saveFailuresProvider`'a `data/feedback.json` altında yazılır. Düzenlemeler bellekte bekler; sonraki geçerli değişiklik hepsini birlikte kaydeder ve hatayı siler.

### `gameConfigSaveStatusProvider`
- **Tip**: `Provider<GameConfigSaveStatus>`
- **Dosya**: `game_config_auto_save_providers.dart`
- **Açıklama**: `game_config.json` kaydetme durumu

### `autoLoadStatusProvider`
- **Tip**: `Provider<AutoLoadStatus>`
- **Dosya**: `auto_load_providers.dart`
- **Açıklama**: Auto-load durumunu (`idle`/`loading`/`loaded`/`failed`) notifier'a dokunmadan okumak için kolaylık provider'ı

### `explorerSelectionProvider`
`screens/explorer/content_explorer_screen.dart` içindeki `StateProvider<SelectedItem?>` seçimi Dashboard, Explorer ve Validation ekranları arasında paylaşır. `selectExplorerItem` başka bir öğeye geçmeden önce `formDraftDirtyProvider` üzerinden taslak kontrolü yapar. `null` genel bakışı açar.

### `formDraftDirtyProvider`
- **Tip**: `StateProvider<bool>`
- **Dosya**: `auto_save_providers.dart`
- **Açıklama**: Content Explorer'da açık olan düzenleme formunda henüz Save'e basılmamış taslak değişiklik olup olmadığını izler.

### `hasUnsavedWorkProvider`
- **Tip**: `Provider<bool>`
- **Dosya**: `auto_save_providers.dart`
- **Bağımlılık**: `formDraftDirtyProvider`, `isDirtyProvider`, `hasSaveErrorProvider`, `savedBaselineProvider`, `contentStateProvider`, üç auto-save controller'ın `hasPendingChange`/`hasPendingSaves`'i
- **Açıklama**: Kaybedilmemesi gereken herhangi bir iş var mı — sayfadan ayrılma uyarısı (`beforeunload`) ve reconnect dialogu bunu kullanır. `isDirtyProvider` yalnızca içerik state'ini baseline'a karşı kıyaslar; form taslakları (`formDraftDirtyProvider`), feedback/game-config'teki bekleyen yazımlar ve hiç baseline almamış (ZIP/local) bir oturum bu olmadan görünmez kalırdı.

### `hasUnsyncedLocalSessionProvider`
- **Tip**: `Provider<bool>`
- **Dosya**: `auto_save_providers.dart`
- **Bağımlılık**: `autoLoadProvider`
- **Açıklama**: Yerel oturum henüz sunucuyla eşitlenmemişse `true` (`hasLoadedOnce && !loadedFromServer`)

---

## Feedback İçerik Provider'ları

### `feedbackContentProvider`
- **Tip**: `StateNotifierProvider<FeedbackContentNotifier, FeedbackContentState>`
- **Dosya**: `feedback_content_providers.dart`
- **Açıklama**: `feedback.json` içeriğinin tek kaynağı. Kategori/alt kategori bazlı mesaj ve unvan CRUD'u. ContentState'ten ayrıdır.

### `feedbackLoadProvider`
- **Tip**: `StateNotifierProvider<FeedbackLoadNotifier, FeedbackLoadStatus>`
- **Dosya**: `feedback_content_providers.dart`
- **Açıklama**: `feedback.json`'ı asset sunucudan yükler

### `feedbackNeedsInitialDataProvider`
- **Tip**: `Provider<bool>`
- **Dosya**: `feedback_content_providers.dart`
- **Açıklama**: Sunucuda dosya yoksa (404) true — ilk verinin oluşturulması gerektiğini bildirir
