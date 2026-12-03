import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidesight/data/models/map_graph.dart';
import 'package:guidesight/domain/voice/fuzzy_matcher.dart';
import 'package:guidesight/domain/voice/voice_command_parser.dart';

List<Poi> _loadPois() {
  final file = File('assets/maps/campus_graph.json');
  final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  return LocalMapGraph.fromJson(map).pois;
}

void main() {
  group('DestinationFuzzyMatcher', () {
    const matcher = DestinationFuzzyMatcher();
    late List<Poi> pois;

    setUp(() {
      pois = _loadPois();
    });

    test('strips filler phrases and matches exact POI', () {
      final res = matcher.match('Please take me to the Main Library', pois);
      expect(res.status, FuzzyMatchStatus.matched);
      expect(res.bestMatch!.name, 'Main Library');
    });

    test('matches typos via Levenshtein and mishearings via phonetic similarity', () {
      final typo = matcher.match('Studnt Caffe', pois);
      expect(typo.status, FuzzyMatchStatus.matched);
      expect(typo.bestMatch!.name, 'Student Cafe');

      final phonetic = matcher.match('farmacy', pois);
      expect(phonetic.status, FuzzyMatchStatus.matched);
      expect(phonetic.bestMatch!.name, 'Campus Pharmacy');
    });

    test('triggers disambiguation when multiple POIs match closely', () {
      final res = matcher.match('science', pois);
      expect(res.status, FuzzyMatchStatus.ambiguous);
      final names = res.candidates.map((c) => c.poi.name).toList();
      expect(names, contains('Science Building'));
      expect(names, contains('Social Science Building'));

      final resolved = matcher.resolveDisambiguation(
        'the second one',
        res.candidates.take(2).map((c) => c.poi).toList(),
      );
      expect(resolved, res.candidates[1].poi);
    });

    test('returns noMatch for gibberish', () {
      final res = matcher.match('zxqv blorf 1234', pois);
      expect(res.status, FuzzyMatchStatus.noMatch);
      expect(res.bestMatch, isNull);
    });
  });

  group('VoiceCommandParser', () {
    test('parses all always-on navigation commands', () {
      expect(VoiceCommandParser.parseGlobalCommand('stop'), VoiceCommand.stop);
      expect(VoiceCommandParser.parseGlobalCommand('repeat please'), VoiceCommand.repeat);
      expect(VoiceCommandParser.parseGlobalCommand('where am I'), VoiceCommand.whereAmI);
      expect(VoiceCommandParser.parseGlobalCommand('how far'), VoiceCommand.howFar);
      expect(
        VoiceCommandParser.parseGlobalCommand('cancel navigation'),
        VoiceCommand.cancelNavigation,
      );
      expect(VoiceCommandParser.parseGlobalCommand('pause'), VoiceCommand.pause);
      expect(VoiceCommandParser.parseGlobalCommand('resume'), VoiceCommand.resume);
    });

    test('parses yes/no confirmations accurately', () {
      expect(VoiceCommandParser.parseConfirmation('yes confirm'), ConfirmationReply.yes);
      expect(VoiceCommandParser.parseConfirmation('no try again'), ConfirmationReply.no);
      expect(VoiceCommandParser.parseConfirmation('maybe later'), ConfirmationReply.unknown);
    });
  });
}

