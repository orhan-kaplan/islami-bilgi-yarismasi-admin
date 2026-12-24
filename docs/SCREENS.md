# Ekranlar ve Navigasyon (Screens)

## Ana Navigasyon Yapısı

`AppShell` (`lib/presentation/router/app_router.dart`) uygulamanın ana iskeletidir. Sol tarafta `NavigationRail`, sağ tarafta aktif ekran gösterilir.

```
AppShell (Scaffold + Row) — ConsumerStatefulWidget
├── NavigationRail (sol panel)
│   ├── leading: Connectivity indicator (yeşil/kırmızı nokta)
│   ├── Tab 0: Dashboard     (Home)
│   ├── Tab 1: Explorer      (Content Explorer)
│   ├── Tab 2: Rewards       (Ödüller)
│   ├── Tab 3: Hadiths       (Hadisler)
│   ├── Tab 4: Assets        (Asset Yönetimi)
│   ├── Tab 5: Feedback     (Mesajlar)
│   ├── Tab 6: Game         (game_config.json)
│   ├── Tab 7: Validation   (Validasyon Raporu)
│   └── trailing: Unsaved changes indicator (turuncu nokta, tüm sayfalarda görünür)
├── BeforeUnloadGuard (tarayıcı kapatma koruması)
├── AppShortcuts (global klavye kısayolları)
└── Expanded (sağ panel — aktif ekran)
```

### go_router ile StatefulShellRoute

```dart
StatefulShellRoute.indexedStack(
  builder: (context, state, navigationShell) {
    return Consumer(builder: (context, ref, _) {
      return BeforeUnloadGuard(
        child: AppShortcuts(
          onUndo: ..., onRedo: ..., onExport: ...,
          onFocusSearch: ..., onShowHelp: ...,
          child: AppShell(navigationShell: navigationShell),
        ),
      );
    });
  },
  branches: [...],
)
```

### Klavye Kısayolları (AppShortcuts)

| Kısayol | Aksiyon |
|---------|---------|
| `Ctrl/Cmd + Z` | Undo (metin alanı dışında) |
| `Ctrl/Cmd + Shift + Z` | Redo (metin alanı dışında) |
| `Ctrl/Cmd + S` | Server bağlıysa: tüm bekleyenleri sunucuya yazar (`saveAllToServerWithFeedback`) / Bağlı değilse: Export ZIP |
| `Ctrl/Cmd + E` | Export ZIP (`exportZipDownload`) |
| `Ctrl/Cmd + F` | Explorer ağacını gösterir ve arama alanına odaklanır |
| `Ctrl + Alt + P` / `Cmd + Option + P` | Explorer JSON önizlemesini açar veya kapatır |
| `?` | Kısayollar yardım dialogu (metin alanı dışında) |

Metin alanı aktifken undo/redo/? kısayolları bastırılır (native text editing korunur).

**Kaydet / export yardımcıları** (`widgets/shared/save_export_actions.dart`): kaydetme için Ctrl+S ve reconnect dialogunun "Save to Server" butonu, export için Ctrl+E / bağlantısız Ctrl+S ve Dashboard'daki "Export ZIP" butonu aynı yardımcıları kullanır (her biri kendi kopyasını taşırken kopyalar birbirinden ayrılmıştı; ör. Ctrl+E bağlıyken de baseline'ı ilerletiyordu):
- `saveAllToServer(ref)` sunucudan yüklenmiş oturumda bekleyen kayıtları tamamlar. Değişmemiş, sürümü izlenen dosyaları yeniden yazmaz. Henüz sunucuyla eşitlenmemiş yerel oturumda tüm dolu içerik dosyalarını kuyruğa alır. Sürüm takibi başlamamış, yazılabilir feedback ve oyun ayarlarını da kaydeder. Üç kanal da başarılı olduğunda `markSyncedToServer()` çağrılır.
- `saveAllToServerWithFeedback` başlangıçta atlanan dosyaları, hata durumunda dosya başına hata nedenini gösterir. **412** görürseniz yerel düzenlemelerin bir kopyasını alın, güncel dosyaları yeniden yükleyip değişiklikleri tekrar uygulayın. **428** için `ETag` başlığını tarayıcıya açan bir sunucudan yeniden yükleyin.
- `exportZipDownload(context, ref)`: ZIP'i üretip indirir. `feedback.json` / `game_config.json` yalnızca yüklenmişse (ya da import edilmişse) eklenir; eklenmeyenler snackbar'da adıyla söylenir. Saved baseline yalnızca **bağlı değilken** ilerler (ZIP o zaman kayıt yerine geçer; Ctrl+E dahil bağlıyken baseline'a dokunmaz). Validation hatası "Export Blocked", diğer hatalar "Export Failed" dialogunda gösterilir.

### BeforeUnloadGuard

Unsaved changes varken tarayıcı sekmesini kapatmaya çalışıldığında native `beforeunload` dialogu gösterilir.

### Yeniden bağlantı

Kaydedilmemiş değişiklikler veya sunucuyla eşitlenmemiş bir yerel oturum varsa "Server Reconnected" açılır. Karar verilene kadar içerik, feedback ve oyun ayarları için hem otomatik kayıt hem sunucuya elle kayıt bekletilir.

- **Save to Server** bekleyen değişiklikleri üç kanalda kaydeder. Onaylanmış bir ZIP/JSON import'unun dosyaları aynı yoldaki verilerin üzerine yazılır. Bu sekmenin hiç okumadığı diğer dosyalar için aşağıdaki soru açılır.
- **Dismiss** yerel düzenlemeleri korur. Sonraki düzenlemeler de dahil olmak üzere otomatik kayıt, bağlıyken Ctrl/Cmd+S ile elle kayıt başlatılana kadar duraklar.
- **Reload from Server** devam eden yazmaların bitmesini bekler. Başarıyla yüklenen her kanalda sunucudaki veri yerel taslağın yerini alır. Yükleme kısmen başarısız olursa "Reload incomplete. Auto-save remains paused." görünür. Başarısız kanaldaki bekleyen değişiklikler korunur.

**Hiç okunmamış dosyalar.** Sunucu açılmadan ya da yükleme başarısızken eklenen içerik sunucudaki dosyaları bilmez. Elle kayıt (Ctrl/Cmd+S ve "Save to Server") ilk dosyayı yazmadan önce yazacağı dosyaların tümünü denetler (`_prepareSave`, `save_export_actions.dart`). Dosyalardan biri okunamazsa hiçbir şey yazılmaz. Sunucuda zaten bulunanlar varsa "Files Already on the Server" onları listeler:

- **Cancel** hiçbir şey yazmaz, çalışma panelde kalır.
- **Export ZIP** dialogu kapatmadan yedek indirir.
- **Reload from Server** sekmede eklenen her şeyi siler ve sunucudaki içeriği yükler. Yükleme başarısız olursa yerel çalışma korunur.
- **Replace Server Files** listelenen dosyaları yalnızca bu sekmedeki kayıtlarla değiştirir. Dosya bu sırada değiştiyse yazma 412 ile durur ve sonraki elle kayıt yeniden sorar.

Aynı adımda, bağlantı yokken verilen ID'lerden sunucunun daha önce kullandıkları yenileriyle değiştirilir (`ServerIdCountersSync.settleLocalIds`). "Replace" seçilse de eski ID'ler yeni kayıtlara verilmez. Yenilenmesi gereken bir ID varsa, kaydı silinmiş ya da geri alınmış olsa bile, undo geçmişi, son düzenlemeler ve Explorer seçimi temizlenir. Mesaj bunu ve kaç kaydın değiştiğini söyler. Denetim sürerken ikinci bir kayıt başlamaz. Explorer'da kaydedilmemiş bir form açıksa kayıt başlamaz.

### Navigasyon

- `StatefulShellRoute.indexedStack` ile her branch kendi state'ini korur
- `NavigationRail.onDestinationSelected` → `navigationShell.goBranch(index)`
- `labelType: NavigationRailLabelType.all` — tüm etiketler her zaman görünür

## Ekran Detayları

### DashboardScreen (`screens/dashboard/dashboard_screen.dart`)

Ana sayfa. İçerik durumunu özetler ve import/export işlemlerini başlatır.

**Gösterilen bilgiler:**
- Series, Books, Levels ve Questions sayaçları kullanılabilir genişliğe göre dört, iki veya tek sütunda gösterilir. Sayaca tıklayarak başlık, yol veya ID ile kayıt aranabilir ve seçilen kayıt Explorer'da açılabilir
- "New question" bölüm seçiminin ardından yeni soru formunu açar
- "Session activity" bekleyen dosyaları, kayıt hatalarını ve oturumdaki son sunucu kaydı ile tam doğrulamanın saatlerini gösterir. Denetim eksikken bulunan kayıp görsel sayısı alt sınır olarak verilir. "Resume unsaved form" gizlenmiş düzenleyiciyi taslağı koruyarak açar
- "Recently edited" Explorer genel bakışıyla aynı son düzenlemeleri gösterir
- İçerik varsa Health Score kartı hata ve uyarı sayılarını gösterir. Görsel denetimi sürerken, sunucu çevrimdışıyken veya denetim eksik kaldığında yüzde ve başarı mesajı yerine denetim durumu görünür. Eksik denetim "Re-run asset checks" ile tekrarlanabilir
- Auto-load durumu (loading banner, failed banner with retry). Failed banner
  hatanın kendisini de gösterir; `/api/health` cevap verdiyse "sunucuyu başlat"
  komutu yerine bozuk dosyayı bildirir (`autoLoadErrorProvider`)
- Boş state uyarısı — `ContentState.hasAnyContent` false iken (hadis/ödül de
  içerik sayılır) ve auto-load sürerken gösterilmez
- Kritik hatalar özeti (ilk 5 error) — **yalnızca error varken**; satırlar ve
  "... and N more" tıklanınca `/validation`'a gider

**Kullanıcı etkileşimleri:**
- "Import" butonu → file_picker ile ZIP/JSON seçimi → `ZipImporter` → state güncelleme
  - ERROR seviyesinde import issue varsa hiçbir şey uygulanmaz ("Import Blocked")
  - Kaydedilmemiş değişiklik varsa önce onay sorulur: import mevcut state'i ezer
    **ve** undo geçmişiyle son düzenlemeleri temizler, iptal edilirse hiçbir şey değişmez
  - Bu sekmenin sunucudan hiç okumadığı bir dosya import ediliyorsa (ör. yükleme
    başarısızken) da onay sorulur ("Replace Server Files?") ve dosyalar listelenir
  - Okunamayan dosya / desteklenmeyen tür / birden çok ZIP seçimi sessizce
    düşmez: SnackBar ya da "Import Issues" listesinde bildirilir
  - Sonuçta hangi dosyaların değiştiği ve undo geçmişinin silindiği söylenir
  - Auto-load sürerken devre dışı (biten yükleme ile yarışmasın)
  - Bağlıyken ID'si olmayan sorular için sunucuda bir ID aralığı rezerve edilir (`reserveIds(IdKind.question, count: n)`) ve numaralama oradan başlar; rezerve edilemezse "Nothing was imported" denir ve hiçbir şey uygulanmaz. Bağlı değilken yerel sayaçlar kullanılır
  - Bağlıyken import sonrası tüm dosyalar `queueAllFiles()` ile yazılmak üzere zamanlanır
- "Export ZIP" butonu → `zipExporterProvider` → tarayıcı indirme
  - İçerik yokken veya auto-load sürerken devre dışı, sebebi tooltip'te
  - ZIP indirmesi sunucuya yazmaz: yalnız **bağlı değilken** saved baseline'ı
    ilerletir, aksi halde dirty göstergesi susardı (Ctrl+E ile aynı `exportZipDownload`)
  - Validation dışı hatalar "Export Failed" dialogunda gösterilir
- "Open Explorer" → içerik varsa `/explorer` sayfasını açar
- "Validate All" butonu → `/validation` sayfasına yönlendirme
- "Retry" butonu (auto-load başarısız olduğunda) → Tarayıcıda içerik varsa onay ister, ardından `performAutoLoad(force: true)` ile yeniden yükler

**Kullandığı provider'lar:**
- `autoLoadProvider` / `autoLoadErrorProvider` — Auto-load durumu ve hata detayı
- `totalCountsProvider` — Aggregate sayılar
- `lastServerSaveProvider`, `lastFullValidationProvider` — Oturumdaki kayıt ve denetim saatleri
- `recentEditsProvider` — Son düzenlemeler
- `healthScoreProvider` / `assetCheckNoticeProvider` — Sağlık skoru ve görsel denetimi durumu
- `validationErrorsProvider` / `validationWarningsProvider` — Sorun listeleri
- `contentStateProvider` — Import/export için state erişimi
- `zipExporterProvider` — Export servisi

---

### ContentExplorerScreen (`screens/explorer/content_explorer_screen.dart`)

Master-detail layout ile içerik ağacını görüntüler ve düzenler.

**Panel düzeni**

Gezinme çubuğundan sonra Explorer'a kalan genişlik kullanılır. Panel değiştirirken düzenleme taslağı korunur.

| Genişlik (mantıksal piksel) | Görünen paneller |
|---|---|
| 600'den az | Ağaç, düzenleyici veya JSON önizlemesinden biri |
| 600–899 | Düzenleyici ve daraltılabilir ağaç. JSON açıldığında ağacın yerini alır |
| 900–1199 | Düzenleyici ve ağaç. JSON açıldığında ağacın yerini alır |
| 1200 ve üzeri | Ağaç, düzenleyici ve isteğe bağlı JSON önizlemesi |

Yan yana düzende ağaç, düzenleyiciye en az 300 piksel kalacak şekilde 280–600 piksel arasında ayarlanabilir. JSON önizlemesi 300 piksel genişliğindedir.

**Toolbar özellikleri:**
- Undo/Redo butonları (canUndo/canRedo durumuna göre aktif/pasif)
- "Show Explorer overview" seçimi kaldırır. Kaydedilmemiş taslak varsa önce onay istenir
- Kaydedilmemiş değişiklik varsa "Changes" düğmesi `changelogProvider` listesini açar. Dar araç çubuğunda aynı işlev "Unsaved changes" simgesindedir
- "Bulk Add Questions" butonu (sadece level seçiliyken görünür)
- JSON Preview toggle butonu

**Arama:**
- TreePanel üstünde arama alanı (Ctrl+F ile focus, "Clear search" ile temizleme)
- Türkçe-duyarlı case-insensitive arama; sorgu trim edilir ve yazma 200 ms durunca uygulanır (`debouncedSearchQueryProvider`)
- Sadece eşleşen öğeler ve ataları gösterilir. Arama alanında ↓ ve Enter beklemeden sorguyu uygular ve kapalı dalları açarak ilk eşleşmeye gider. Enter ayrıca formu açar
- Ağaçta ↑/↓ görünür satırlar arasında gezinir. → dalı açar veya ilk çocuğa gider. ← dalı kapatır veya üst öğeye gider. Enter odaktaki kaydı açar
- Eşleşen öğeler highlight edilir (bold + primary color)

**Drag & Drop:**
- Arama kapalıyken seri, kitap ve level'lar sürüklenebilir
- Drag handle (≡) ile sıralama değiştirme
- Arama aktifken drag devre dışı

**Kullanıcı etkileşimleri:**
- Ağaçta öğe seçimi → düzenleyicide form açılır (açık formda kaydedilmemiş taslak değişiklik varsa `formDraftDirtyProvider` üzerinden önce "Discard unsaved changes?" onayı istenir)
- Form üzerinden CRUD işlemleri (history push ile undo desteği; Undo/Redo sonrası açık formlar `didUpdateWidget` ile alanlarını anında tazeler)
- Soru formunda "Preview" butonu (`QuestionDraftController`) henüz kaydedilmemiş canlı taslak alanlarını önizler
- Sıralama değiştirme (drag-drop)
- Toplu soru ekleme (Bulk Add): bağlıyken tüm aralık sunucuda tek koşullu yazmayla rezerve edilir, rezerve edilemezse hiçbir soru eklenmez. Sorular `addQuestions` ile tek işlemde eklenir
- Yeni soru oluşturma (`EditPanel`): bağlıyken ID önce sunucuda rezerve edilir, edilemezse soru oluşturulmaz
- JSON preview görüntüleme
- Panel genişliği ayarlama (divider sürükleme)

**Silme (edit modundaki formların başlığında kırmızı çöp kutusu):**

| Form | Tooltip | Guard |
|------|---------|-------|
| SeriesForm | `Delete series` | Kitabı varsa bloklanır, gerekçe snackbar'da |
| BookForm | `Delete book` | Level'ı varsa **veya** bir ödül onu açıyorsa bloklanır |
| LevelForm | `Delete level (cascades to questions)` | Guard yok; kalan level'lar 1..N yeniden numaralanır |
| QuestionForm | `Delete question` | Guard yok |

- Hepsi `ConfirmDialog` ile onay ister; iptal edilirse state'e de geçmişe de dokunulmaz.
- Guard bloklarsa undo yığınına hiçbir şey yazılmaz.
- Silme başarılıysa `explorerSelectionProvider` temizlenir ve panel `ExplorerOverview` görünümüne döner.
- Create modundaki formlarda silme butonu yoktur.

Yeni kitapta `book_order` seçili serideki kitap sayısının bir fazlasıdır. `BookForm` seri değiştiğinde önizlemeyi günceller ve kayıt sırasında sırayı yeniden hesaplar.

**Oluşturma formlarında ID (`CreateFormId` mixin, `widgets/forms/create_form_id.dart`):** SeriesForm / BookForm / LevelForm create modunda salt okunur ID alanı, yükleme adı ve kayıt hep aynı numarayı kullanır. Bağlı değilken form bir sonraki yerel ID'yi gösterir ve sayaçlar yükseldikçe (başka form kaydetti, undo, birleştirme) onu izler. Bağlıyken ID, ilk kalıcı ihtiyaçta (görsel yükleme ya da Save) sunucuda rezerve edilir (`claimCreateId`); öncesinde alan yalnızca bir sonraki yerel ID'yi önizler, rezervasyon başka oturum o ID'yi aldıysa daha yükseğe düşebilir. Rezerve edilip kaydedilmeyen ID boşta kalır (ID'ler kalıcı olduğundan boşluk zararsızdır). `guardedSave` çift tıklamayı / Enter+tıklamayı tek kayda indirir (ikincisi alınmış ID'yi kullanımda bulup rezervasyonsuz taze ID alırdı). Kayıt `add*`'in döndürdüğü ID'ye yönlendirir; BookForm'da ID kayıt anında değişirse varsayılan `book_<id>.json` dosya adı da yeni ID'ye taşınır.

**Düzenleme formlarına dışarıdan gelen güncelleme (`form_field_sync.dart`):** Üst widget ağaçta başka bir yerde olan her değişiklikte (sıralama `level_order`'ı yeniden numaralar, toplu ekleme, undo) forma yeni model örneği verir. `didUpdateWidget` artık tüm alanları sıfırlamaz: alan yalnızca model o alanı değiştirdiyse **ve** alan hâlâ önceki model değerini gösteriyorsa (kullanıcı dokunmadıysa) güncellenir (`syncTextFromModel` / `syncValueFromModel`); başka bir kayda geçildiyse hepsi sıfırlanır. Eskiden yazılmış ama kaydedilmemiş girdi sessizce siliniyor, `formDraftDirtyProvider` ise true kalıyordu. Level/Book/Series formları ve soru alt formları (çoktan seçmeli, true/false, sıralama, eşleştirme) bunu kullanır.

**Formların kaydı bloklayan içeriği engellemesi:**
- Eksik seri bağlantısında `BookForm`, geçersiz doğru şıkta `MultipleChoiceForm` ilgili seçimi boş gösterir. Bilinmeyen soru türünde `QuestionForm` desteklenen bir tür seçilmesini ister ve mevcut soru alanlarını yeni forma aktarır.
- `MultipleChoiceForm`: Option C/D zorunludur (boş veya boşluktan oluşan değer reddedilir);
  boş bir şıkkı `correct_option` olarak seçmek de reddedilir — bkz. VALIDATION_RULES.md kural 10.18 ve 10.21.
- `SortingForm` / `MultipleChoiceForm` / `MatchingForm`: tekrar eden içerik (sorting öğeleri trim sonrası birebir; çoktan seçmeli şıklar ve matching'in her sütunu Türkçe-duyarsız-harf) çakışan alanda adını veren hata (`Same as Option B ...`, `Same as Pair B`) ile reddedilir — bkz. VALIDATION_RULES.md kural 10.22, 10.23, 10.24. `TrueFalseForm` şık metinlerini `ValidationRules.trueFalseOptionA/B`'den yazar (kural 10.25).
- `LevelForm` / `BookForm`: inline görsel seçici, yüklemeden sonra ContentState'e
  yazmadan önce formu `validate()` eder. Form geçersizse görsel sunucuya yüklenmiştir
  ama modele işlenmez; kullanıcıya alanları düzeltip Save'e basması söylenir.
  (Eskiden validasyonsuz commit ediliyor, boş zorunlu alanlar diske gidiyordu.)

**Inline görsel seçicide ad çakışması (`InlineImagePicker`):** Kayıtta görsel zaten varsa yeni dosya aynı yolun üzerine yazılır. Görseli olmayan kayıtta standart ad (`book_<id>`, `level_<id>`, `book_<id>_reward`) sunucuda zaten varsa (409), o yolu bir kitap, bölüm ya da ödül kullanmıyorsa sessizce üzerine yazılır. Kullanılıyorsa dosya `_<zaman damgası>` ekli yeni bir adla yüklenir; örneğin başka kitaba taşınan bir ödül eski dosya adını korur ve yeni ödül onun görselini ezmemelidir. Ünvanların `profile_image` referansları sayılmaz: ünvanlar ödül görsellerini bilerek paylaşır.

**SelectedItem sealed class:**
```dart
sealed class SelectedItem {}
// Mevcut öğe seçimi → EditPanel edit modunda form açar (silme butonu görünür)
class SelectedSeries extends SelectedItem { final int seriesId; }
class SelectedBook extends SelectedItem { final int bookId; }
class SelectedLevel extends SelectedItem { final String contentFile; final int levelId; }
class SelectedQuestion extends SelectedItem { final String contentFile; final int levelId; final int questionIndex; }
// Create tetikleyicileri → EditPanel boş form açar (silme butonu yok)
class CreateSeries extends SelectedItem {}
class CreateBook extends SelectedItem { final int seriesId; }
class CreateLevel extends SelectedItem { final String contentFile; final int bookId; }
class CreateQuestion extends SelectedItem { final String contentFile; final int levelId; }
```
`null` → `ExplorerOverview` açılır. "New series" ve en az bir seri varsa "New book" oluşturma formlarını açar. "Recently edited" güncel içerikte tekil kimliğiyle bulunabilen son beş farklı seri, kitap, bölüm veya soruyu listeler.
Ağaçtaki `+` butonları (Add Series / Add Book / Add Level / Add Question) ilgili
`Create*` variant'ını seçer.

**Kullandığı provider'lar:**
- `contentStateProvider` — CRUD işlemleri
- `explorerSelectionProvider` — Seçili öğe veya oluşturma formu
- `historyProvider` — Undo/redo
- `recentEditsProvider` — Son düzenlemeler
- `canUndoProvider`, `canRedoProvider` — Buton durumları
- `isDirtyProvider` — Unsaved indicator
- `jsonPreviewVisibleProvider` — JSON panel toggle
- `searchQueryProvider`, `debouncedSearchQueryProvider`, `searchResultProvider` — Arama
- `searchFocusNodeProvider` — Ctrl+F focus
- `allSeriesProvider` — Sıralı seri listesi
- `booksForSeriesProvider(seriesId)` — Seri bazlı kitaplar
- `levelsForBookProvider(contentFile)` — Kitap bazlı level'lar

---

### RewardsScreen (`screens/rewards/rewards_screen.dart`)

Ödül rozetlerinin listesi ve CRUD yönetimi.

**Gösterilen bilgiler:**
- Ödül listesi (title, description, asset_image, unlock_book_id)
- Toplam ödül sayısı

**Kullanıcı etkileşimleri:**
- Yeni ödül ekleme — "Unlock Book" listesinde yalnızca henüz ödülü olmayan kitaplar çıkar (kitap başına tek ödül)
- Mevcut ödülü düzenleme — kendi kitabı listede kalır, ödülü olan diğer kitaplar çıkmaz. Bağlı kitap bulunamazsa "Unlock Book" seçimi boş açılır
- Ödül silme (onay dialogu; iptal edilirse geçmişe de yazılmaz)
- Ödül önizleme (telefon mockup'ı)

**Kullandığı provider'lar:**
- `contentStateProvider` — Reward CRUD işlemleri
- `historyProvider` — Ekleme/güncelleme/silme undo yığınına yazılır
- `isServerConnectedProvider` — Thumbnail'ları asset sunucudan çekmek için

---

### HadithsScreen (`screens/hadiths/hadiths_screen.dart`)

Hadis listesi ve CRUD yönetimi.

**Gösterilen bilgiler:**
- Hadis listesi (text, source)
- Toplam hadis sayısı

**Kullanıcı etkileşimleri:**
- Yeni hadis ekleme (popup: Hadith, Source, Cancel, Save)
- Mevcut hadisi düzenleme (aynı popup)
- Hadis silme (onay dialogu; iptal edilirse geçmişe de yazılmaz)
- Hadis önizleme (telefon mockup'ı)

**Kullandığı provider'lar:**
- `contentStateProvider` — Hadith CRUD işlemleri
- `historyProvider` — Ekleme/güncelleme/silme undo yığınına yazılır

---

### AssetsScreen (`screens/assets/assets_screen.dart`)

Asset dosyalarını (görseller, ses, Lottie animasyonlar, ikonlar) görsel olarak yönetir.

**Layout:**
```
Scaffold
├── AppBar (title: "Assets")
│   └── TabBar (Images, Audio, Lottie, Icons)
└── TabBarView
    ├── ImagesTab — Klasör sidebar + görsel grid
    ├── AudioTab — Ses dosyaları listesi + oynatma
    ├── LottieTab — Animasyon önizleme kartları
    └── IconsTab — İkon grid
```

**Images Tab (`images_tab.dart`):**
- Sol sidebar: `images/` altındaki klasörleri listeler (natural sort)
- Sağ grid: Seçili klasördeki görselleri thumbnail olarak gösterir (natural sort)
- Her kart: Thumbnail, dosya adı, boyut, Replace/Delete butonları
- "Add New Image" butonu → file_picker → server'a upload
- "New Folder" butonu → klasör adı dialogu (`_NewFolderDialog`; kendi `TextEditingController`'ını taşır ve route ile birlikte dispose eder) → server'da oluşturma. `AssetPathUtils.sanitizeFolderName` sunucunun `pubspec.yaml`'a yazamadığı karakterleri (`' " , # : [ ] { } \\` ve kontrol karakterleri) de siler, sonuç "Will be created as" ipucunda görünür. Klasör `pubspec.yaml`'a eklenemezse (`bundleImageFolder`: hata ya da sunucunun `skipped` listesi) mesaj görsellerin uygulamaya girmeyeceğini söyler. `BookForm` yeni kitabın klasörü için aynı kontrolü kullanır
- Delete: önce içerik referansı (book/level/reward `asset_image`), sonra uygulama kodu referansı (`confirmAssetDelete`) — ikisinden biri varsa blokla, değilse onay al

**Kod referansı koruması (Images / Audio / Icons — `asset_delete_guard.dart`):**
Simgeler, sesler ve bazı görseller (ör. `images/seed/profile_icon_seed.webp`) hiçbir içerik JSON'unda değil, yalnızca mobil uygulamanın kodunda kullanılır; içerik referans kontrolü bunları göremiyordu ve silinince uygulamada kırık görsel/sessiz ses çıkıyordu. Silmeden önce `AssetServerClient.findCodeReferences()` sunucuya sorulur: kod kullanıyorsa "Cannot Delete" dialogu `dosya:satır` listesiyle çıkar ve silme yapılmaz (dosya Replace ile değiştirilmeli). Kontrol başarısız olursa onay dialogu "Could not check whether the app's code uses this file." uyarısını taşır.

**Audio Tab (`audio_tab.dart`):**
- Ses dosyaları listesi (filename, boyut, play/pause, Replace, Delete)
- Browser audio playback (HTMLAudioElement via `package:web`)
- "Add New Audio" butonu
- Delete: kod referansı koruması (yukarıda)

**Lottie Tab (`lottie_tab.dart`):**
- İki bölüm: Root level (`lottie/`) ve Feedback (`lottie/feedback/`)
- `SliverGrid.builder` canlı önizleme kartlarını kaydırdıkça oluşturur. `cacheExtent: 0` ile ilerideki satırlar önceden oynatılmaz.
- Kart tıklama → büyük önizleme dialogu (Replace/Delete)
- Upload öncesi Lottie yapı doğrulama (v, layers, w, h alanları)
- Delete önce `feedbackContentProvider` ve `gameConfigProvider` içindeki referansları denetler. Referans varsa silme engellenir.
- Ardından her iki klasörde de `confirmAssetDelete(requireCodeCheck: true)` mobil kodu denetler. Kodda kullanım bulunursa veya sorgu başarısız olursa **Cannot Delete** açılır. Yalnızca kontrol başarılıysa ve referans yoksa silme onayı istenir.

**Icons Tab (`icons_tab.dart`):**
- İkon grid (thumbnail, dosya adı, Replace/Delete)
- "Add New Icon" butonu
- Delete: kod referansı koruması (yukarıda)

**Kullandığı provider'lar:**
- `assetListProvider(path)` — Dizin listeleme (FutureProvider.family, `asset_list_providers.dart`)
- `assetServerClientProvider` — HTTP işlemleri
- `contentStateProvider` — Images Tab'ın referans kontrolü için (book/level/reward `asset_image`)
- `feedbackContentProvider`, `gameConfigProvider` — Lottie Tab'ın referans kontrolü için
- `isServerConnectedProvider` — Bağlantı durumu

---

### FeedbackScreen (`screens/feedback/feedback_screen.dart`)

Feedback mesajlarının yönetimi. Kategorilere göre tab'lı yapı.

**Layout:**
```
Scaffold
├── AppBar (title: "Feedback", search icon)
│   └── TabBar (Quiz, Speed Quiz, Time, Comeback, Streak, Titles, Learned)
└── TabBarView
    ├── Quiz — Subcategory accordion + mesaj kartları
    ├── Speed Quiz — Subcategory accordion + mesaj kartları
    ├── Time — Subcategory accordion + mesaj kartları
    ├── Comeback — Düz mesaj listesi + FAB
    ├── Streak — Subcategory accordion + mesaj kartları
    ├── Titles — Unvan kartları + FAB
    └── Learned — Subcategory accordion + mesaj kartları
```

**Önizleme Diyaloğu (`FeedbackPreviewDialog`):**
- Telefon mockup çerçevesi içinde feedback mesajının mobil görünümü
- Ekran bağlamı kategoriye göre **otomatik** belirlenir (tab seçimi yok):
  - quiz, speed_quiz → QuizResultPreview
  - time, comeback, streak → DashboardPreview. Comeback ve Streak için seçilen animasyon `shouldRepeat` ayarıyla oynar. Yol boşsa, yükleme başarısızsa veya hareket azaltılmışsa emoji gösterilir.
  - learned → LearnedQuizResultPreview
- Streak açıklamasındaki gün, mobilde günlük bölüm hedefinin karşılandığı seri günüyle tam eşleşmelidir. Örneğin 7. günün animasyonu 8. gün gösterilmez.
- "Test on device" butonu: Asset sunucu bağlıysa aktif, preview'ı emülatöre gönderir
- Sunucu kontrol edilirken buton "Checking server…" gösterir; bağlı değilse uyarı banner'ı çıkar ve tooltip nedeni söyler

**Mesaj / Unvan Ekleme–İptal Davranışı:**
- "+" butonu → boş mesaj oluşturulur ve edit modunda açılır
- İptal edilirse → boş mesaj listeden kaldırılır (hiçbir şey oluşmaz)
- "Add title" de aynı şekilde: boş unvan kartı edit modunda açılır, iptal edilirse kaldırılır
- Boş kart listede dururken `feedback.json` kaydedilmez (kural 10.29): kırmızı noktanın tooltip'i bölümü ve sırayı söyler. Kart doldurulunca ya da kaldırılınca bekleyen tüm değişiklikler kaydedilir
- Mevcut kayıt düzenlenip iptal edilirse → eski hali korunur (edit modunda seçilen/kaldırılan Lottie dahil)
- Kart düzenleme açıkken liste değişip kart başka bir kayda bağlanırsa form kapanır — bayat düzenleme yanlış kaydın üzerine yazamaz
- Sıralama sürüklemesi uzun basmayla başlar; kısa sürükleme listeyi kaydırır
- Meta'da tanımlı olmayan alt kategori anahtarları da bölüm olarak listelenir (gizli içerik kalmaz)

**Kullandığı provider'lar:**
- `feedbackLoadProvider` — Yükleme durumu (retry butonu için)
- `feedbackContentProvider` — Feedback CRUD işlemleri
- `gameConfigProvider` — Eşik / saat dilimi etiketleri (salt okunur)

`feedbackAutoSaveProvider` arka planda çalışır. Sunucuya elle kayıt sırasında `saveAllToServer` bu kanalın `flushPendingSave()` metodunu çağırır.

Streak sekmeleri `feedback.json` anahtarlarından üretilir (`3 gün serisi`); 3/7/30 zorunlu değildir. Bant ekleme FAB'ı yoktur.

---

### GameConfigScreen (`screens/game_config/game_config_screen.dart`)

`data/game_config.json` düzenleme. ContentState'e karışmaz.

**Yüklenmeden düzenleme kapalıdır:** `game_config.json` yüklenene (ya da ZIP ile import edilene) kadar durum varsayılan değerlerdir ve yükleme düzenlemeyi ezerdi; bu yüzden `idle` durumunda form `IgnorePointer` + devre dışı alanlarla gösterilir ve üstte "game_config.json is not loaded yet — editing is disabled" banner'ı çıkar. Metin alanları (`_BoundTextField`) `initialValue` yerine controller kullanır ve odakta değilken dışarıdan değişen değeri (ZIP import, reload) gösterir; yazarken kullanıcının metni korunur, odak kaybında kayıtlı değer geri gelir. Lives alanı odak durumunu `livesFieldEditingProvider`'a bildirir: içerik validator'ı her tuş vuruşunda değil blur'da yeniden çalışır.

**Bölümler:** Quiz (can, puan, routing), Hızlı quiz süre/eşikler, öğrenilen bantlar, günlük hedef + comeback, saat dilimleri, lottie kısa yolları, copy.

**Yerleşim:** Pencere ≥ 1000px ise solda bölüm navigasyonu (`SECTIONS` başlığı, `gameConfigNavItemKey(<bölüm başlığı>)` ile adreslenir); dar pencerede navigasyon düşer, form tam genişliğe yayılır. Form tek bir `SingleChildScrollView` — tüm alanlar eager build edilir, bu sayede navigasyon `Scrollable` offset'i hesaplayıp ilgili bölüme kaydırabilir ve kaydırmaya göre aktif bölümü işaretler. İçerik 920px'de sınırlanır ve kısa alanlar yer varsa iki kolona dizilir; öncesinde tek haneli girişler 1600px'lik pencerede baştan sona uzuyordu.

Her bölüm ikon + tek satırlık açıklama taşıyan bir kart; bölüme ait validasyon hatası varsa hem kart başlığında hem navigasyonda hata sayısı rozeti çıkar (validator mesajları `quiz.`, `speed_quiz.`, `learned_bands`, `comeback.`/`daily_goal.`, `time_slots`, `lottie.`, `copy.` önekleriyle bölümlere eşlenir).

Debounced auto-save (`data/game_config.json`). Validasyon hatası kaydı bloklar; hata listesi ekranın üstünde kaydırılabilir bir banner'da (tema error token'ları) gösterilir.

Sayısal alanlar parse edilemeyen veya boş girişi sessizce yutmaz — alan altında hata gösterir ve kayıtlı değer korunur. 0–1 aralığındaki accuracy alanları suffix'te yüzde karşılığını gösterir; lottie alanları `assets/lottie/` önekini salt görsel olarak taşır (değere yazılmaz, yazılırsa validasyon hata verir). Routing listesi numaralandırılmıştır ve "ilk eşleşen kazanır" notunu taşır; öğrenilen bantlar `≥`/`>` kuralını, saat dilimleri de aralığı satır başlığında özetler. Günün boşta kalan veya çakışan aralıkları Time slots bölümünün üstünde uyarı olarak adlandırılır (kural 11.9) ve kaydı bloklamaz.

AppBar chip'i bağlantı kopukken "Saved" demez; bekleyen değişiklik varsa "Offline — not saved" gösterir. Chip renkleri tema token'larından gelir — "Saved" için `AdminSemanticColors.success`, hata için `colorScheme.error` (eskiden sabit `Colors.green`/`Colors.grey` idi).

**Kullandığı provider'lar:**
- `gameConfigProvider`
- `gameConfigLoadProvider`
- `gameConfigAutoSaveProvider`
- `isServerConnectedProvider` — AppBar chip'inin "Saved" / "Offline — not saved" ayrımı için
- `livesFieldEditingProvider` — Lives alanı odaktayken validator'ın `lives` değerini dondurur

---

### ValidationReportScreen (`screens/validation/validation_report_screen.dart`)

Tüm validasyon sonuçlarını detaylı gösterir.

**Gösterilen bilgiler:**
- Error bölümü: Kırmızı ikonlu error listesi
- Warning bölümü: Turuncu ikonlu warning listesi
- Her issue: sourceFile, jsonPath, message
- AppBar hata ve uyarı sayılarının yanında denetim sürerken "Checking", denetim tamamlanamadığında "Incomplete" gösterir
- Görsel denetiminin sürdüğü, atlandığı veya eksik kaldığı hem boş raporda hem de sorun listesinin üstünde belirtilir. Listelenemeyen dizinler ayrı satırlarda gösterilir. Eksik denetim "Retry checks" ile yeniden başlatılabilir. Başarı mesajı tüm denetimler tamamlanıp sorun kalmadığında gösterilir

**Kullanıcı etkileşimleri:**
- `issue_editor.dart` dizi indekslerini kaynak dosyanın özgün sırasına göre çözer. Tek bir hedef belirlenebiliyorsa seri, kitap, bölüm ve sorular "Edit in Explorer" ile açılır. Kaydedilmemiş taslak varsa `selectExplorerItem` seçimi değiştirmeden önce onay ister. Seçim başarılı olunca arama temizlenir. Hadis ve ödüller kendi düzenleme diyaloglarında açılır
- `asset_image` uyarısında kısayol yalnızca aynı dosyada o yolu kullanan tek bir kitap, bölüm veya ödül varsa görünür
- Satırdaki kopyala ikonu → `jsonPath`'i panoya kopyalar (Explorer'da elle arama
  gerekmez)
- AppBar'daki "Re-run asset checks" ikonu `retryAssetChecks` ile `assetListProvider` ve `assetInspectionProvider` önbelleklerini yeniler. Asset sekmeleri ve görsel/Lottie
  seçicileri yüklemeden sonra ilgili dizini zaten kendileri invalidate eder, bu yüzden
  uyarı çoğu zaman elle tazelemeden düşer

**Kullandığı provider'lar:**
- `validationErrorsProvider` — `ContentValidator` hataları
- `validationWarningsProvider` — `ContentValidator` ve eksik görsel uyarıları
- `assetCheckNoticeProvider` — Denetim durumu ve listelenemeyen dizinler

`healthScoreProvider` bu ekranda kullanılmaz — sağlık skoru yalnızca DashboardScreen'de gösterilir.
