import 'package:alive_flutter_app/config/org_structure.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('leadershipPeople', () {
    test('lists one entry per person, not per office', () {
      // 10 trustees (Jerry + 9) plus the 5 other office holders. Before
      // grouping, kOrgOffices had 12 rows and repeated several names.
      expect(leadershipPeople.length, 15);

      final names = leadershipPeople.map((p) => p.name).toList();
      // A person holding two offices must appear once, not twice.
      expect(names.toSet().length, names.length);
    });

    test('groups every office a person holds under their name', () {
      OrgPerson personNamed(String name) =>
          leadershipPeople.firstWhere((p) => p.name == name);

      expect(
        personNamed('Timothy Olodude').offices.map((o) => o.id),
        containsAll(<String>['treasurer', 'director_logistics']),
      );
      expect(
        personNamed('Emenike Ekechi').offices.map((o) => o.id),
        containsAll(<String>[
          'director_evangelism',
          'director_programming',
          'director_health',
        ]),
      );
      // The board chair also holds the trustee office, and must not be
      // listed twice because of it.
      final chair = personNamed('Jerry Kwarba');
      expect(chair.isBoardChair, isTrue);
      expect(
        chair.offices.map((o) => o.id),
        containsAll(<String>['board_of_trustees', 'trustee']),
      );
    });

    test('trustees and BOD members hold their mapped board offices', () {
      final imoh = leadershipPeople.firstWhere((p) => p.name == 'Imoh Imeh');
      expect(imoh.isTrustee, isTrue);
      expect(imoh.isBodMember, isTrue);
      expect(imoh.offices.map((o) => o.id), containsAll(<String>['bod', 'trustee']));

      for (final name in ['Okechukwu Elechi', 'Nancy Elechi']) {
        final person = leadershipPeople.firstWhere((p) => p.name == name);
        expect(person.isBodMember, isTrue);
        expect(person.offices.single.id, 'bod');
      }
    });

    test('trustee-only leaders are flagged restricted, public officers are not', () {
      expect(
        leadershipPeople
            .where((p) => p.name == 'Jerry Kwarba')
            .single
            .isRestricted,
        isTrue,
      );
      expect(
        leadershipPeople
            .where((p) => p.name == 'Timothy Olodude')
            .single
            .isRestricted,
        isFalse,
      );
    });
  });
}
