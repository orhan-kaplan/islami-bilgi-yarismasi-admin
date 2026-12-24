# Validasyon Kuralları (Validation Rules)

`ContentValidator` sınıfı (`lib/data/services/content_validator.dart`) quiz içeriğinin (series/books/rewards/hadiths/content) tüm yapısal ve semantik kurallarını kontrol eder.

> `game_config.json` için ayrı bir validator vardır: `GameConfigValidator.validateGameConfigData()` (`lib/data/services/game_config_validator.dart`), Game Config ekranını ve `gameConfigAutoSaveProvider`'ı aynı error/warning + save-gating modeliyle korur — bkz. `docs/SERVICES.md`.

## Error-Level Kurallar

Error-level kurallar iki yeri birden bloklar:

- **ZIP export** — tek bir error bile tüm export'u durdurur (`ValidationBlockedExportException`).
- **Per-file auto-save** — `isSaveAllowedForFile()` yalnızca issue'nun `sourceFile`'ına bakar, yani bir content dosyasındaki tek bir error o dosyanın tamamının (içindeki bütün level ve soruların) sunucuya yazılmasını durdurur. Bağımsız dosyalar kaydedilmeye devam eder. `books.json` yeni bir kitap veya içerik bağlantısı ekliyorsa kayıt, ilgili dosyanın geçerli ve güncel hâli sunucuya yazılana kadar bekler.

Warning-level kurallar ikisini de bloklamaz.

| ID | Kural Adı | Açıklama | sourceFile | jsonPath Örneği |
|---|-----------|----------|------------|-----------------|
| `10.1` | Level ID unique (global) | Level ID'leri tüm kitaplar genelinde benzersiz olmalı. Çakışma, ID'yi taşıyan **her** content dosyasına ayrı ayrı raporlanır — per-file save gating yalnızca issue'nun adını verdiği dosyayı bloklar | `content/book_1.json` | `$.levels[0].id` |
| `10.1b` | Question ID unique (global) | Her sorunun pozitif tamsayı bir `id`'si olmalı ve ID'ler tüm kitaplar genelinde benzersiz olmalı. Eksik ID de hatadır. Çakışma, level ID'deki gibi ID'yi taşıyan **her** content dosyasına raporlanır | `content/book_1.json` | `$.levels[0].questions[2].id` |
| `10.2` | Level → Book FK | Level'ın `book_id`'si mevcut bir kitaba işaret etmeli | `content/book_1.json` | `$.levels[0].book_id` |
| `10.3` | Book → Series FK | Kitabın `series_id`'si mevcut bir seriye işaret etmeli | `books.json` | `$[0].series_id` |
| `10.4` | Book ID unique | Kitap ID'leri pozitif tamsayı ve benzersiz olmalı | `books.json` | `$[1].id` |
| `10.5` | Series ID unique | Seri ID'leri pozitif tamsayı ve benzersiz olmalı | `series.json` | `$[0].id` |
| `10.6` | Level order sequential | Her content file içinde `level_order` değerleri 1'den başlayarak ardışık olmalı | `content/book_1.json` | `$.levels` |
| `10.7` | Book order sequential | Her seri içinde `book_order` değerleri 1'den başlayarak ardışık olmalı | `books.json` | `$[1].book_order` |
| `10.8` | Series sort_order sequential | `sort_order` değerleri 1'den başlayarak ardışık olmalı | `series.json` | `$[2].sort_order` |
| `10.9` | correct_option valid | `correct_option` sadece "A", "B", "C", "D" değerlerinden biri olabilir; boş/yalnızca boşluk olan değeri yalnızca 10.17 raporlar | `content/book_1.json` | `$.levels[0].questions[2].correct_option` |
| `10.10` | true_false: option_c/d empty | `true_false` tipindeki sorularda `option_c` ve `option_d` boş string olmalı | `content/book_1.json` | `$.levels[0].questions[0].option_c` |
| `10.11` | matching: pipe separator | `matching` tipindeki sorularda her option **tam olarak bir** `\|` karakteri içermeli (uygulama option'ı sol/sağ olarak ikiye böler; başka her durumda "Hata" render eder) | `content/book_2.json` | `$.levels[1].questions[3].option_a` |
| `10.12` | sorting: correct_option = "A" | `sorting` tipindeki sorularda `correct_option` her zaman "A" olmalı; boş değeri yalnızca 10.17 raporlar | `content/book_1.json` | `$.levels[2].questions[0].correct_option` |
| `10.13` | content_file existence | Kitabın `content_file` alanı sadece dosya adı olmalı (path prefix yok) ve contentFiles map'inde bulunmalı | `books.json` | `$[0].content_file` |
| `10.14` | asset_image prefix | `asset_image` yolları "assets/" ile başlamalı (books, levels, rewards) | `books.json` | `$[0].asset_image` |
| `10.15` | Reward → Book FK | Ödülün `unlock_book_id`'si mevcut bir kitaba işaret etmeli | `rewards.json` | `$[0].unlock_book_id` |
| `10.17` | Required fields non-empty | Zorunlu alanlar boş string olmamalı; yalnızca boşluktan oluşan metin de boş sayılır. Boş `option_a`/`option_b`/`correct_option` yalnızca bu kuralla raporlanır — 10.9, 10.11, 10.12, 10.18 ve 10.25 boş alanı atlar, aynı hata ikinci kez yazılmaz (series.name, book.title/description/content_file, level.title/category_name, question.question_text/option_a/option_b/correct_option, reward.title/description/asset_image, hadith.text/source) | çeşitli | `$[0].title` |
| `10.18` | correct_option dolu şıkka işaret etmeli | `correct_option`'ın gösterdiği `option_x` boş string olamaz (yalnızca C/D kontrol edilir; boş `option_a`/`option_b` 10.17'ye aittir) (yalnızca boşluktan oluşan metin de boş sayılır) — uygulama harfi index'e çevirip o option'ı doğru cevap diye render eder, boş string seçilemeyen bir cevaptır. `true_false` sorularda `option_c`/`option_d` boş olduğu için en sık buradan kaçar (C/D gösteren doğru-yanlış sorusu) | `content/book_1.json` | `$.levels[0].questions[2].correct_option` |
| `10.19` | type whitelist | `type` yalnızca `multiple_choice`, `true_false`, `matching`, `sorting` olabilir (uygulama tanımadığı tipi sessizce çoktan seçmeliye düşürür) | `content/book_1.json` | `$.levels[0].questions[1].type` |
| `10.20` | sorting: 4 dolu item | `sorting` tipindeki sorularda `option_c` ve `option_d` boş olamaz; yalnızca boşluktan oluşan metin de boş sayılır (uygulama dört option'ı karıştırıp tüm listeyi karşılaştırır) | `content/book_1.json` | `$.levels[2].questions[0].option_c` |
| `10.21` | multiple_choice: 4 dolu şık | `multiple_choice` tipindeki sorularda (`type` hiç yazılmamışsa varsayılan da `multiple_choice`'tır) `option_c` ve `option_d` boş olamaz; yalnızca boşluktan oluşan metin de boş sayılır — uygulama her zaman dört şık kartı çizer, boş şık oyuncunun dokunup can kaybedebileceği boş bir karttır. `BulkImporter` aynı kuralı paylaşır | `content/book_1.json` | `$.levels[0].questions[0].option_c` |
| `10.22` | sorting: öğeler benzersiz | `sorting` sorularında dört öğe birbirinden farklı olmalı. Karşılaştırma trim sonrası **birebir** (büyük/küçük harf duyarlı): oyuncuya aynı görünen öğelerde uygulama sırayı tam string eşitliğiyle kontrol ettiği için hangisinin nereye gideceği anlaşılamaz; yalnızca harf farkı olan öğeler görünür biçimde farklıdır, izinlidir. Her fazladan kopya için ayrı issue üretilir; boş öğeler tekrar sayılmaz. `BulkImporter` paylaşır | `content/book_1.json` | `$.levels[2].questions[0].option_b` |
| `10.23` | multiple_choice: şıklar farklı | `multiple_choice` sorularında dört şık trim + Türkçe büyük/küçük harf katlamasıyla (`İ`→`i`, `I`→`ı`) birbirinden farklı olmalı; oyuncu doğru kartı ikizinden ayıramaz. Her fazladan kopya için ayrı issue; boş şıklar tekrar sayılmaz. `BulkImporter` paylaşır | `content/book_1.json` | `$.levels[0].questions[0].option_b` |
| `10.24` | matching: sol/sağ yarılar farklı | `matching` sorularında sol yarılar kendi aralarında, sağ yarılar kendi aralarında farklı olmalı (büyük/küçük harf duyarsız, Türkçe katlama). Bir çiftin solu başka çiftin sağıyla aynı olabilir (farklı sütun). Eşleşme konuma göre yapıldığı için aynı sütunda iki aynı kart cevabı yazı-tura yapar. Her fazladan kopya için ayrı issue; `BulkImporter` paylaşır | `content/book_2.json` | `$.levels[1].questions[3].option_b` |
| `10.25` | true_false: sabit şık metinleri | `true_false` sorularında `option_a` tam olarak `Doğru`, `option_b` tam olarak `Yanlış` olmalı (büyük/küçük harf dahil). Mobil uygulama A = doğru, B = yanlış'ı koda gömer; başka metin oyuncuya cevabın anlamadığı bir şey gösterir. Boş değerler 10.17'ye aittir. `BulkImporter` normalizasyonu bu metinleri zaten yazar | `content/book_1.json` | `$.levels[0].questions[0].option_a` |
| `10.26` | matching: çiftin iki yanı dolu | `matching` çiftinde `\|` işaretinin her iki tarafında da metin olmalı (yalnızca boşluk da boş sayılır); uygulama aksi halde oyuncunun eşleştirmesi gereken boş bir kart çizer. `BulkImporter` paylaşır | `content/book_2.json` | `$.levels[1].questions[3].option_c` |
| `10.27` | One reward per book | Aynı `unlock_book_id`'ye birden fazla ödül bağlanamaz; çakışan **her** ödüle raporlanır. Mobil uygulama kitabın ödülünü tek satır bekleyerek okur — ikinci ödül kitap bitişinde sonuç ekranını kilitliyordu. Ödül formları zaten ödülü olan kitapları listelemez (`booksAvailableForReward`) | `rewards.json` | `$[2].unlock_book_id` |
| `10.28` | Content-file book_id consistency | Content file içindeki tüm level'ların book_id'si, o dosyayı referans eden kitabın ID'si ile eşleşmeli. Aynı `content_file`'ı birden fazla kitap gösteriyorsa (multi-reference) her kitap için `books.json`'a ayrıca hata verilir | `content/book_1.json` | `$.levels[0].book_id` |

## Warning-Level Kurallar

Warning-level kurallar **export'u bloklamaz**. Tavsiye niteliğindedir. Kural 11.7 `quiz.lives` değerine bağlı olduğundan Game Config ekranında `lives` değiştirmek içerik health score'unu da değiştirebilir.

| ID | Kural Adı | Açıklama | sourceFile | jsonPath Örneği |
|---|-----------|----------|------------|-----------------|
| `11.2` | Empty explanation | Sorunun `explanation` alanı null veya boş string | `content/book_1.json` | `$.levels[0].questions[1].explanation` |
| `11.3` | Missing asset file | `asset_image` (books/levels/rewards) veya `profile_image` (`feedback.json` titles) sunucudaki dosya sisteminde bulunamıyor | ilgili her kaynak dosya (`books.json`/`content/*.json`/`rewards.json`/`feedback.json`) | `asset_image` / `profile_image` |
| `11.4` | Duplicate question_text | Whitespace normalize edildikten sonra (trim + collapse) aynı soru metni birden fazla yerde bulunuyor | `content/book_2.json` | `$.levels[1].questions[0].question_text` |
| `11.5` | Level without questions | Level'ın hiç sorusu yok. Uygulamada "Soru bulunamadı." gösterir ve hiç tamamlanamaz: sonraki level'lar, sonraki kitap ve kitabın ödülü kilitli kalır. Yeni oluşturulan level soru eklenene kadar boş olduğu için hata değil uyarıdır | `content/book_1.json` | `$.levels[3].questions` |
| `11.5` | Book without levels | Kitabın content dosyası boş. Kitap hiç tamamlanmış sayılmaz; serideki sonraki kitaplar kilitli kalır | `content/book_4.json` | `$.levels` |
| `11.6` | Orphan content file | Hiçbir kitabın `content_file`'ı tarafından adlandırılmayan content dosyası: uygulama yalnızca kitapların adlandırdığı dosyaları okur, bu yüzden dosya oyunculara hiç ulaşmaz (ör. kitabı silindikten sonra diskte kalan dosya ya da level'ları başka bir kitaba ait olduğunu söyleyen dosya). Dosya başına tek issue; mesaj level'ların hangi kitap(lar)a ait olduğunu iddia ettiğini ve elle düzeltmeyi (diskte dosyayı sil/yeniden adlandır ya da bir kitabın `content_file`'ını bu dosyaya ayarla) söyler. Admin aracı iki nedeni de düzeltemediği (level'ın `book_id`'si ve kitabın `content_file`'ı düzenlenemez) için error değil uyarıdır; error olsaydı ZIP export'u ve dosyanın auto-save'ini kalıcı olarak bloklardı. Kök nedeni başka kural zaten raporluyorsa **atlanır**: dosyanın level'ları var ve hiçbiri mevcut bir kitabı göstermiyorsa (10.2); bir level'ın kitabının `content_file`'ı eksikse (10.13) ya da başka bir kitapla paylaşılıyorsa (birden fazla kitabın aynı `content_file`'ı göstermesi, error); veya dosya adı, eksik bir `content_file` ile harf ve path prefix'i yok sayılarak eşleşiyorsa (10.13, ör. `book_1.json` için `Book_1.json` ya da `content/book_1.json`) | `content/book_9.json` | `$` |
| `11.7` | Level shorter than lives | Yalnızca `0 < soru sayısı < quiz.lives` olduğunda uyarı çıkar. Oyuncu tüm soruları yanlış yanıtladığında bile en az bir canı kalır. Boş bölüm için yalnızca 11.5 geçerlidir. Soru sayısı can sayısına eşit veya daha fazlaysa ya da `validateAll` çağrısında `lives` yoksa 11.7 uyarısı çıkmaz. `validationResultsProvider` bu değeri `game_config.json` dosyasından iletir. `ZipExporter` değeri iletmez. | `content/book_1.json` | `$.levels[0].questions` |
| `11.8` | Book without reward | Hiçbir ödülün `unlock_book_id`'si göstermediği kitap: kitabı bitirmek rozet açmaz. Yeni kitabın ödülü oluşturulana kadar ödülü olmadığı için hata değil uyarıdır | `books.json` | `$[2]` |

### `game_config.json` uyarısı — `ContentValidator`'ın dışında

| ID | Kural Adı | Açıklama | Metin örneği |
|---|-----------|----------|--------------|
| `11.9` | Time slots cover the day once | Saat dilimleri günün her dakikasını tam bir kez kapsamalı. `timeSlotWarnings()` boşta kalan ve çakışan aralıkları gece yarısını aşanlar dahil adlandırır. Mobil uygulama çakışmada listedeki ilk dilimi, boşlukta en son biten dilimle devam eder (birlikte bitenlerden listede önce geleni). Sınır taşımak iki alanı sırayla değiştirdiği için hata değil uyarıdır | `No slot covers 10:00 – 11:00. The app uses "morning" there.` |

Uyarı yalnızca Game Config ekranının Time slots bölümünde görünür. Kaydı ve ZIP export'u bloklamaz, health score'a girmez. Başlangıcı ve bitişi aynı olan dilim zaten hatadır; düzeltilene kadar 11.9 hesaplanmaz.

### Missing asset file kontrolü — `ContentValidator`'ın dışında

`11.3` kuralını `assetInspectionProvider` (`lib/presentation/providers/validation_providers.dart`) sunucuya bağlıyken çalıştırır. `contentStateProvider` ve `feedbackContentProvider` üzerindeki görsel yolu imzalarını izler, klasörleri paralel listeler. Eksik görseli kullanan **her** kaynak dosya için uyarı üretir.

404 yanıtında klasördeki referanslar eksik sayılır. Diğer listeleme hatalarında ilgili klasör `uncheckedDirectories` listesine girer. Diğer klasörlerin uyarıları korunur. `allValidationResultsProvider` senkron sonuçları `missingAssetValidationProvider` uyarılarıyla birleştirir (`skipLoadingOnReload: true`).

Denetim sürerken, bağlantı yokken veya denetim eksik kaldığında Dashboard yüzde göstermez ve Validation başarı mesajı vermez. Validation ekranında "Checking" devam eden denetimi, "Incomplete" tamamlanamayan denetimi belirtir. Denetim durumu tek başına hata veya uyarı sayısını değiştirmez.

## `feedback.json` Kuralları

`validateFeedbackSchema()` (`lib/data/services/feedback_validator.dart`) `feedback.json`'u denetler. Her ihlal error-level'dir: ZIP export'u ve `data/feedback.json` auto-save'ini bloklar. Bu ihlaller `ValidationIssue` değildir; Validation ekranına ve health score'a girmez. Auto-save beklerken neden, kayıt hatası olarak gösterilir (AppShell'deki kırmızı noktanın tooltip'i ve elle kayıttaki snackbar). Şema denetimlerinin tamamı için bkz. `docs/SERVICES.md`.

| ID | Kural Adı | Açıklama | Hata metni örneği |
|---|-----------|----------|-------------------|
| `10.29` | Feedback texts non-empty | Her mesajın (quiz, speed_quiz, time, comeback, streak, learned) `title` ve `message` alanı ile her oyuncu ünvanının `title` alanı dolu olmalı; yalnızca boşluktan oluşan metin de boş sayılır. Mobil uygulama bu metinleri olduğu gibi gösterir. `emoji`, `icon`, `lottie_asset` ve `profile_image` kurala dahil değildir. Sıra numarası ekrandaki kartlar gibi 1'den başlar | `quiz.perfect, message 4: title and message must not be empty`, `titles, title 5: title must not be empty` |

## Health Score Formülü

```
healthScore = max(0, 100 - (errorCount × 10 + warningCount × 2))
```

| Durum | Sonuç |
|-------|-------|
| 0 error, 0 warning | 100 |
| 1 error, 0 warning | 90 |
| 0 error, 5 warning | 90 |
| 5 error, 0 warning | 50 |
| 10 error, 0 warning | 0 |
| 3 error, 10 warning | max(0, 100 - 50) = 50 |

Score her zaman 0–100 arasında clamp edilir.

## Export Davranışı

| Durum | Export |
|-------|--------|
| 0 error, 0 warning | ✅ Başarılı |
| 0 error, N warning | ✅ Başarılı (warning'ler göz ardı edilir) |
| N error, M warning | ❌ Bloklanır (`ValidationBlockedExportException`) |

### ValidationBlockedExportException

Export bloklandığında fırlatılan exception, sadece ERROR-level issue'ları içerir:

```dart
class ValidationBlockedExportException implements Exception {
  final List<ValidationIssue> errors;
}
```

## Formda Önlenen Kurallar

Bazı kurallar ContentValidator'a hiç ulaşmadan formda durdurulur — bir dosyanın
tamamının kaydını bloklayan içeriğin en baştan üretilmemesi için:

| Kural | Nerede durdurulur |
|-------|-------------------|
| 10.18 — correct_option dolu şıkka işaret etmeli | `MultipleChoiceForm` dropdown validator'ı boş `option_x` seçimini reddeder; dropdown boş C/D öğesini devre dışı bırakır |
| 10.21 — multiple_choice: 4 dolu şık | `MultipleChoiceForm` Option C/D alanları zorunludur (etiket `Option C *`/`Option D *`); boş veya boşluktan oluşan değer `Option X must not be empty` ile reddedilir |
| 10.22 — sorting: öğeler benzersiz | `SortingForm` her öğe alanında trim sonrası birebir eşleşmeyi `Same item as Option X — every item must be unique` ile reddeder |
| 10.23 — multiple_choice: şıklar farklı | `MultipleChoiceForm` Türkçe-duyarsız-harf eşleşmesini `Same as Option X (ignoring case) — options must differ` ile reddeder |
| 10.24 — matching: sol/sağ yarılar farklı | `MatchingForm` her sütunu ayrı karşılaştırır; çakışan alana `Same as Pair X` hatası verir |
| 10.25 — true_false: sabit şık metinleri | `TrueFalseForm` kullanıcıdan metin almaz, `ValidationRules.trueFalseOptionA/B` yazar |
| 10.17 — zorunlu alanlar boş olamaz (level/kitap) | `LevelForm`/`BookForm` hem Save'de hem görsel seçici commit'inde `validate()` çalıştırır |

Bu kapılar validator'ın yerini almaz; import ve elle düzenlenmiş JSON hâlâ
yalnızca ContentValidator'dan geçer.

## Validasyon Sabitleri

`lib/core/constants/validation_rules.dart` dosyasında merkezi olarak tanımlıdır:

```dart
class ValidationRules {
  static const validCorrectOptions = {'A', 'B', 'C', 'D'};
  static const validTrueFalseCorrectOptions = {'A', 'B'};
  static const validQuestionTypes = {'multiple_choice', 'true_false', 'matching', 'sorting'};
  static const matchingSeparator = '|';
  static const sortingCorrectOption = 'A';
  static const trueFalseOptionA = 'Doğru';
  static const trueFalseOptionB = 'Yanlış';
  static const sortingItemMatch = TextMatch.exact;
  static const multipleChoiceOptionMatch = TextMatch.turkishCaseInsensitive;
  static const matchingHalfMatch = TextMatch.turkishCaseInsensitive;
  static const assetImagePrefix = 'assets/';
}
```

`TextMatch` (`exact` / `turkishCaseInsensitive`) ve tekrar bulan yardımcılar (`duplicateGroups`, `duplicatesOf`, `turkishCaseFold`) `lib/core/utils/text_comparison.dart` içindedir; validator ve formlar aynı fonksiyonları kullanır, böylece form validator'ın reddedeceği soruyu kabul etmez.
