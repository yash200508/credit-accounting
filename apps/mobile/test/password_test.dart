import 'package:bunk_mobile/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StationClient extends Fake implements SupabaseClient {
  @override
  final _StationAuth auth = _StationAuth();
}

class _StationAuth extends Fake implements GoTrueClient {
  int attempts = 0;
  String? rejection;

  @override
  Future<UserResponse> updateUser(
    UserAttributes attributes, {
    String? emailRedirectTo,
  }) async {
    attempts++;
    if (rejection != null) {
      throw AuthException('Raw server detail', code: rejection);
    }
    return UserResponse.fromJson({});
  }
}

void main() {
  for (final te in [false, true]) {
    testWidgets(
      'New password policy and correction in ${te ? "Telugu" : "English"}',
      (t) async {
        final db = _StationClient();
        int completed = 0;
        await t.pumpWidget(
          MaterialApp(
            home: SetPassword(db: db, te: te, done: () => completed++),
          ),
        );
        expect(
          find.textContaining(te ? 'కనీసం 12' : 'at least 12'),
          findsOneWidget,
        );
        final field = find.byType(TextField);
        Future<void> save(String text) async {
          await t.enterText(field, text);
          await t.pump();
          final button = find.text(
            te ? 'పాస్‌వర్డ్ సేవ్ చేయండి' : 'Save password',
          );
          await t.ensureVisible(button);
          await t.tap(button);
          await t.pumpAndSettle();
        }

        for (final invalid in [
          'Aa1!bcdefgh', // 11 characters
          'AA1!BCDEFGHI', // missing lowercase
          'aa1!bcdefghi', // missing uppercase
          'Aab!bcdefghi', // missing digit
          'Aa1bbcdefghi', // missing punctuation
          'Aa1 bcdefghi', // whitespace alone does not count as a symbol
        ]) {
          await save(invalid);
          expect(
            find.textContaining(te ? 'నిబంధనలకు' : 'doesn’t meet'),
            findsOneWidget,
          );
        }
        expect(db.auth.attempts, 0);
        expect(completed, 0);

        db.auth.rejection = 'weak_password';
        await save('Aa1!bcdefghi');
        expect(
          find.textContaining(te ? 'మరింత బలమైన' : 'stronger password'),
          findsOneWidget,
        );
        expect(find.textContaining('Raw server detail'), findsNothing);
        db.auth.rejection = 'same_password';
        await save('Aa1@bcdefghi');
        expect(
          find.textContaining(te ? 'ప్రస్తుత' : 'current one'),
          findsOneWidget,
        );
        expect(completed, 0);

        db.auth.rejection = null;
        await save('Aa1#bcdefghi');
        expect(db.auth.attempts, 3);
        expect(completed, 1);
        expect(
          find.textContaining(te ? 'ప్రస్తుత' : 'current one'),
          findsNothing,
        );
      },
    );
  }
}
