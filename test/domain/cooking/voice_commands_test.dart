// Todd's change (1.0.6): what hands-free Cook mode understands.
import 'package:coquina/domain/cooking/voice_commands.dart';
import 'package:test/test.dart';

VoiceCommand? p(String s) => VoiceCommands.parse(s);

void main() {
  test('next and back', () {
    expect(p('next step'), isA<VoiceNext>());
    expect(p('Next.'), isA<VoiceNext>());
    expect(p('okay go on'), isA<VoiceNext>());
    expect(p('go back'), isA<VoiceBack>());
    expect(p('previous step'), isA<VoiceBack>());
  });

  test('a step by number, in digits or words', () {
    expect(p('step 3'), const VoiceGoTo(3));
    expect(p('go to step three'), const VoiceGoTo(3));
    expect(p('Step 12'), const VoiceGoTo(12));
    expect(p('step for'), const VoiceGoTo(4)); // what the recognizer often hears
    expect(p('step 0'), isNull);
  });

  test('read a step, or the one on screen', () {
    expect(p('read step 2'), const VoiceRead(2));
    expect(p('can you read step two to me'), const VoiceRead(2));
    expect(p('read it'), const VoiceRead());
    expect(p('repeat that'), const VoiceRead());
    expect(p('say it again'), const VoiceRead());
  });

  test('quiet stops reading', () {
    expect(p('stop'), isA<VoiceQuiet>());
    expect(p('be quiet'), isA<VoiceQuiet>());
  });

  test('kitchen chatter does nothing', () {
    expect(p(''), isNull);
    expect(p('where did I put the salt'), isNull);
    expect(p('the oven is hot'), isNull);
  });

  test('the first guess that is a command wins', () {
    expect(VoiceCommands.parseAny(<String>['necks deep', 'next step']), isA<VoiceNext>());
    expect(VoiceCommands.parseAny(<String>[]), isNull);
  });
}
