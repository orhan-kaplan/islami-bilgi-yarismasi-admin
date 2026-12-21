import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:islami_bilgi_yarismasi_admin/core/constants/asset_server_config.dart';
import 'package:islami_bilgi_yarismasi_admin/data/models/feedback_models.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/preview/dashboard_preview.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/preview/phone_mockup_frame.dart';
import 'package:islami_bilgi_yarismasi_admin/presentation/widgets/preview/preview_tokens.dart';
import 'package:lottie/lottie.dart';

void main() {
  /// Wraps [DashboardPreview] in a minimal [MaterialApp] for testing.
  Widget createTestWidget({
    required FeedbackMessageModel message,
    required String category,
    String? subcategory,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 900,
          child: DashboardPreview(
            message: message,
            category: category,
            subcategory: subcategory,
          ),
        ),
      ),
    );
  }

  group('DashboardPreview — time kategorisi render doğrulaması', () {
    /// Validates: Gereksinimler 3.3
    testWidgets('renders greeting text "Esselamü Aleyküm,"', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Seher Bülbülü',
        message: '',
        emoji: '🌅',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'time',
      ));

      final greetingFinder = find.text('Esselamü Aleyküm,');
      expect(greetingFinder, findsOneWidget);

      final greetingWidget = tester.widget<Text>(greetingFinder);
      expect(greetingWidget.style?.fontFamily, 'Nunito');
      expect(greetingWidget.style?.fontSize, 13);
      expect(greetingWidget.style?.fontWeight, FontWeight.w500);
      expect(greetingWidget.style?.letterSpacing, 0.2);
    });

    testWidgets('renders title + " Ahmet" for time category', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Seher Bülbülü',
        message: '',
        emoji: '🌅',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'time',
      ));

      final titleFinder = find.text('Seher Bülbülü Ahmet');
      expect(titleFinder, findsOneWidget);

      final titleWidget = tester.widget<Text>(titleFinder);
      expect(titleWidget.style?.fontFamily, 'Nunito');
      expect(titleWidget.style?.fontSize, 20);
      expect(titleWidget.style?.fontWeight, FontWeight.w800);
      expect(titleWidget.style?.color, Colors.white);
    });

    testWidgets('renders profile avatar with gold border', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Seher Bülbülü',
        message: '',
        emoji: '🌅',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'time',
      ));

      // Find the 68x68 avatar container with gold border
      final avatarContainer = find.byWidgetPredicate((widget) {
        if (widget is Container && widget.decoration is BoxDecoration) {
          final decoration = widget.decoration as BoxDecoration;
          if (decoration.shape == BoxShape.circle && decoration.border != null) {
            final border = decoration.border as Border;
            return border.top.color == PreviewTokens.goldStart &&
                border.top.width == 3;
          }
        }
        return false;
      });
      expect(avatarContainer, findsOneWidget);

      // Verify the container is 68x68
      final box = tester.getSize(avatarContainer);
      expect(box.width, 68);
      expect(box.height, 68);
    });

    testWidgets('renders rank chip with gold gradient', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Seher Bülbülü',
        message: '',
        emoji: '🌅',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'time',
      ));

      expect(find.text('🏅'), findsOneWidget);
      final chipFinder = find.text('Hafız Adayı');
      expect(chipFinder, findsOneWidget);

      final chipWidget = tester.widget<Text>(chipFinder);
      expect(chipWidget.style?.fontFamily, 'PlayfairDisplay');
      expect(chipWidget.style?.fontSize, 13);
      expect(chipWidget.style?.color, PreviewTokens.goldEnd);
    });
  });

  for (final category in ['comeback', 'streak']) {
    testWidgets('$category uses the message emoji when motion is reduced',
        (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      const message = FeedbackMessageModel(
        title: 'Hoş geldin',
        message: 'Tebrikler!',
        emoji: '🌟',
        lottieAsset: 'feedback/masallah.json',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: category,
      ));

      expect(find.byType(LottieBuilder), findsNothing);
      expect(find.text(message.emoji), findsOneWidget);
    });

    testWidgets(
      '$category previews the configured animation and repeat setting, '
      'falling back to the message emoji on error',
      (tester) async {
        for (final repeat in [false, true]) {
          final asset = 'feedback/$category $repeat.json';
          final message = FeedbackMessageModel(
            title: 'Hoş geldin',
            message: 'Tebrikler!',
            emoji: '🌟',
            lottieAsset: asset,
            shouldRepeat: repeat,
          );
          await tester.pumpWidget(
            createTestWidget(
              message: message,
              category: category,
              subcategory: category == 'streak' ? '30' : null,
            ),
          );

          final animation = find.byType(LottieBuilder);
          expect(animation, findsOneWidget);
          final builder = tester.widget<LottieBuilder>(animation);
          expect(
            (builder.lottie as NetworkLottie).url,
            AssetServerConfig.fileUrl('lottie/$asset'),
          );
          expect(builder.repeat, repeat);

          // Flutter's test HTTP client rejects the asset request.
          await tester.pumpAndSettle();
          expect(find.text(message.emoji), findsOneWidget);
          expect(find.text(message.title), findsOneWidget);
        }
      },
    );
  }

  group('DashboardPreview — comeback kategorisi render doğrulaması', () {
    /// Validates: Gereksinimler 3.4
    testWidgets('renders comeback dialog with dark green background',
        (tester) async {
      const message = FeedbackMessageModel(
        title: 'Hoş Geldin!',
        message: 'Seni özledik, tekrar hoş geldin.',
        emoji: '👋',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'comeback',
      ));

      // Find the comeback dialog container with comebackBg color (#1B5E20)
      final dialogContainer = find.byWidgetPredicate((widget) {
        if (widget is Container && widget.decoration is BoxDecoration) {
          final decoration = widget.decoration as BoxDecoration;
          return decoration.color == PreviewTokens.comebackBg &&
              decoration.borderRadius == BorderRadius.circular(24);
        }
        return false;
      });
      expect(dialogContainer, findsOneWidget);
    });

    testWidgets('renders emoji at 48px font size', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Hoş Geldin!',
        message: 'Seni özledik.',
        emoji: '👋',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'comeback',
      ));

      final emojiFinder = find.text('👋');
      expect(emojiFinder, findsOneWidget);

      final emojiWidget = tester.widget<Text>(emojiFinder);
      expect(emojiWidget.style?.fontSize, 48);
    });

    testWidgets('renders title with PlayfairDisplay 22px bold white',
        (tester) async {
      const message = FeedbackMessageModel(
        title: 'Hoş Geldin!',
        message: 'Seni özledik.',
        emoji: '👋',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'comeback',
      ));

      final titleFinder = find.text('Hoş Geldin!');
      expect(titleFinder, findsOneWidget);

      final titleWidget = tester.widget<Text>(titleFinder);
      expect(titleWidget.style?.fontFamily, 'PlayfairDisplay');
      expect(titleWidget.style?.fontSize, 22);
      expect(titleWidget.style?.fontWeight, FontWeight.bold);
      expect(titleWidget.style?.color, Colors.white);
    });

    testWidgets('renders message with Nunito 16px', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Hoş Geldin!',
        message: 'Seni özledik, tekrar hoş geldin.',
        emoji: '👋',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'comeback',
      ));

      final messageFinder = find.text('Seni özledik, tekrar hoş geldin.');
      expect(messageFinder, findsOneWidget);

      final messageWidget = tester.widget<Text>(messageFinder);
      expect(messageWidget.style?.fontFamily, 'Nunito');
      expect(messageWidget.style?.fontSize, 16);
    });

    testWidgets('renders "DEVAM ET" button', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Hoş Geldin!',
        message: 'Seni özledik.',
        emoji: '👋',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'comeback',
      ));

      expect(find.text('DEVAM ET'), findsOneWidget);
    });

    testWidgets('uses default emoji when emoji field is empty', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Hoş Geldin!',
        message: 'Seni özledik.',
        emoji: '',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'comeback',
      ));

      // Default emoji is 👋 when empty
      final emojiFinder = find.text('👋');
      expect(emojiFinder, findsOneWidget);
    });
  });

  group('DashboardPreview — streak kategorisi render doğrulaması', () {
    /// Validates: Gereksinimler 3.5
    testWidgets('renders flame icon in streak card', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Harika Seri!',
        message: 'Devam et!',
        emoji: '🔥',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'streak',
        subcategory: '7',
      ));

      final flame = find.text('🔥');
      expect(flame, findsOneWidget);
      expect(tester.widget<Text>(flame).style?.fontSize, 36);
    });

    testWidgets('renders streak number from subcategory', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Harika Seri!',
        message: 'Devam et!',
        emoji: '🔥',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'streak',
        subcategory: '14',
      ));

      final numberFinder = find.text('14');
      expect(numberFinder, findsOneWidget);

      final numberWidget = tester.widget<Text>(numberFinder);
      expect(numberWidget.style?.fontFamily, 'Nunito');
      expect(numberWidget.style?.fontSize, 36);
      expect(numberWidget.style?.fontWeight, FontWeight.bold);
      expect(numberWidget.style?.color, Colors.white);
    });

    testWidgets('renders "Gün Serisi" label', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Harika Seri!',
        message: 'Devam et!',
        emoji: '🔥',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'streak',
        subcategory: '7',
      ));

      expect(find.text('Gün Serisi'), findsOneWidget);
    });

    testWidgets('uses default "7" when subcategory is null', (tester) async {
      const message = FeedbackMessageModel(
        title: 'Harika Seri!',
        message: 'Devam et!',
        emoji: '🔥',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'streak',
      ));

      expect(find.text('7'), findsOneWidget);
    });

    testWidgets('renders streak message title and message when provided',
        (tester) async {
      const message = FeedbackMessageModel(
        title: 'Harika Seri!',
        message: 'Devam et, çok iyi gidiyorsun!',
        emoji: '🔥',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'streak',
        subcategory: '7',
      ));

      expect(find.text('Harika Seri!'), findsOneWidget);
      expect(find.text('Devam et, çok iyi gidiyorsun!'), findsOneWidget);
    });
  });

  group('DashboardPreview — Boş alan placeholder gösterimi', () {
    /// Validates: Gereksinimler 8.3
    testWidgets(
        'shows placeholder "(Başlık girilmemiş)" for time category when title is empty',
        (tester) async {
      const message = FeedbackMessageModel(
        title: '',
        message: '',
        emoji: '🌅',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'time',
      ));

      // For time category, empty title shows placeholder in the title text
      final titleFinder = find.text('(Başlık girilmemiş) Ahmet');
      expect(titleFinder, findsOneWidget);
    });

    testWidgets(
        'shows italic placeholder for comeback title when empty',
        (tester) async {
      const message = FeedbackMessageModel(
        title: '',
        message: 'Mesaj var.',
        emoji: '👋',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'comeback',
      ));

      final placeholderFinder = find.text('(Başlık girilmemiş)');
      expect(placeholderFinder, findsOneWidget);

      final placeholderWidget = tester.widget<Text>(placeholderFinder);
      expect(placeholderWidget.style?.fontStyle, FontStyle.italic);
      expect(placeholderWidget.style?.color, const Color(0x80FFFFFF));
    });

    testWidgets(
        'shows italic placeholder for comeback message when empty',
        (tester) async {
      const message = FeedbackMessageModel(
        title: 'Başlık var',
        message: '',
        emoji: '👋',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'comeback',
      ));

      final placeholderFinder = find.text('(Mesaj girilmemiş)');
      expect(placeholderFinder, findsOneWidget);

      final placeholderWidget = tester.widget<Text>(placeholderFinder);
      expect(placeholderWidget.style?.fontStyle, FontStyle.italic);
      expect(placeholderWidget.style?.color, const Color(0x80FFFFFF));
    });

    testWidgets(
        'shows both placeholders for comeback when title and message are empty',
        (tester) async {
      const message = FeedbackMessageModel(
        title: '',
        message: '',
        emoji: '👋',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'comeback',
      ));

      expect(find.text('(Başlık girilmemiş)'), findsOneWidget);
      expect(find.text('(Mesaj girilmemiş)'), findsOneWidget);
    });

    testWidgets(
        'does NOT show placeholders for comeback when fields are filled',
        (tester) async {
      const message = FeedbackMessageModel(
        title: 'Gerçek Başlık',
        message: 'Gerçek Mesaj',
        emoji: '👋',
      );

      await tester.pumpWidget(createTestWidget(
        message: message,
        category: 'comeback',
      ));

      expect(find.text('(Başlık girilmemiş)'), findsNothing);
      expect(find.text('(Mesaj girilmemiş)'), findsNothing);
      expect(find.text('Gerçek Başlık'), findsOneWidget);
      expect(find.text('Gerçek Mesaj'), findsOneWidget);
    });
  });

  group('DashboardPreview — sabit çerçevede taşma koruması', () {
    // Önceki testler 400x900 gibi geniş bir kutu kullandığı için gerçek
    // önizlemede kullanılan 320x693 PhoneMockupFrame'in taşma riskini hiç
    // yakalamıyordu — bu testler asıl çerçeve boyutuyla çalışır.
    Widget createFramedTestWidget({
      required FeedbackMessageModel message,
      required String category,
      String? subcategory,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: Center(
            child: PhoneMockupFrame(
              child: DashboardPreview(
                message: message,
                category: category,
                subcategory: subcategory,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets(
        'long comeback title and message do not overflow the fixed frame',
        (tester) async {
      const message = FeedbackMessageModel(
        title: 'Seni Tekrar Aramızda Görmek Gerçekten Çok Güzel Bir His!',
        message:
            'Bir süredir seni burada göremiyorduk, umarız her şey '
            'yolundadır. Kaldığın yerden devam edebilir, biriken '
            'quizlerini tamamlayarak serine tekrar kaldığın yerden '
            'devam edebilirsin. Seni tekrar aramızda görmek güzel!',
        emoji: '👋',
      );

      await tester.pumpWidget(createFramedTestWidget(
        message: message,
        category: 'comeback',
      ));
      await tester.pumpAndSettle();

      // Bug varken burada comeback dialog kartı sabit 693px'i aşıp
      // RenderFlex overflow fırlatır.
      expect(tester.takeException(), isNull);
    });

    testWidgets('long streak title and message do not overflow the fixed frame',
        (tester) async {
      const message = FeedbackMessageModel(
        title: 'On Dört Gün Boyunca Ara Vermeden Devam Ettin, Harikasın!',
        message:
            'Bu disiplin gerçekten takdire şayan, her gün düzenli olarak '
            'quiz çözerek serini bozmadan sürdürdün. Bu şekilde devam '
            'edersen çok yakında yeni bir ünvan kazanacaksın!',
        emoji: '🔥',
      );

      await tester.pumpWidget(createFramedTestWidget(
        message: message,
        category: 'streak',
        subcategory: '7',
      ));
      await tester.pumpAndSettle();

      // Bug varken burada streak kartı + mesaj kutusu + placeholder'lar
      // sabit 693px'i aşıp RenderFlex overflow fırlatır.
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'two-digit streak count does not overflow the top summary row',
        (tester) async {
      // Kısa başlık/mesaj kasıtlı — bu senaryo yalnızca üst özet satırındaki
      // (emoji + seri sayısı + "Gün Serisi") yatay taşmayı hedefliyor.
      const message = FeedbackMessageModel(
        title: 'Harika Seri!',
        message: 'Devam et!',
        emoji: '🔥',
      );

      await tester.pumpWidget(createFramedTestWidget(
        message: message,
        category: 'streak',
        subcategory: '14',
      ));
      await tester.pumpAndSettle();

      // Bug varken burada üst özet satırı (Row) sabit 320px genişliği aşıp
      // yatay RenderFlex overflow fırlatır.
      expect(tester.takeException(), isNull);
    });
  });
}
