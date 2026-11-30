import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_fitness/sync/gym_sync.dart';

void main() {
  test('sync speed modes', () {
    expect(GymSync.modes, ['fast', 'normal', 'saver', 'manual']);
    final (fe, fd) = GymSync.timingFor('fast');
    expect(fe, const Duration(minutes: 2));
    expect(fd, const Duration(seconds: 10));
    final (ne, _) = GymSync.timingFor('normal');
    expect(ne, const Duration(minutes: 5));
    final (se, sd) = GymSync.timingFor('saver');
    expect(se, const Duration(minutes: 15));
    expect(sd, const Duration(minutes: 1));
    final (me, md) = GymSync.timingFor('manual');
    expect(me, isNull);
    expect(md, isNull);
    // ghalat value = normal
    expect(GymSync.timingFor('xyz').$1, const Duration(minutes: 5));
  });
}
