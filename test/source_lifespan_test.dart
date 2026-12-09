import 'package:einkreader/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Source carries lifespanSecs, defaulting to three days', () {
    const s = Source(type: SourceType.rss, title: 'A', url: 'u', createdAt: 0);
    expect(s.lifespanSecs, 259200);
    expect(Source.fromMap(s.toMap()).lifespanSecs, 259200);
    final forever = Source.fromMap({...s.toMap(), 'lifespan_secs': 0});
    expect(forever.lifespanSecs, 0);
  });

  test('copyWith can change lifespanSecs', () {
    const source = Source(
      type: SourceType.rss,
      title: 'A',
      url: 'u',
      createdAt: 0,
    );

    expect(source.copyWith(lifespanSecs: 0).lifespanSecs, 0);
  });

  test('presets label and shorten the seven lifespans', () {
    expect(LifespanPreset.presets.map((p) => p.seconds), [
      10800,
      28800,
      64800,
      86400,
      259200,
      604800,
      0,
    ]);
    expect(LifespanPreset.shortLabelFor(86400), '1d');
    expect(LifespanPreset.shortLabelFor(259200), '3d');
    expect(LifespanPreset.shortLabelFor(0), 'forever');
    // Values read back from the database need not be one of the presets.
    expect(LifespanPreset.shortLabelFor(21600), '6h');
    expect(LifespanPreset.shortLabelFor(90), '90s');
  });
}
