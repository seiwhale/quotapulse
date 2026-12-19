import 'dart:convert';

class ResetCalendarEntry {
  const ResetCalendarEntry({
    required this.uid,
    required this.summary,
    required this.resetAtUtc,
    this.duration = const Duration(minutes: 15),
    this.description,
    this.url,
  });

  final String uid;
  final String summary;
  final DateTime resetAtUtc;
  final Duration duration;
  final String? description;
  final String? url;
}

class IcsExporter {
  const IcsExporter._();

  static const String _crlf = '\r\n';
  static const int _maxLineOctets = 75;

  static String exportResetEvents(
    List<ResetCalendarEntry> entries, {
    DateTime? dtStampUtc,
    String calendarName = 'QuotaPulse Resets',
  }) {
    final stamp = (dtStampUtc ?? DateTime.now().toUtc()).toUtc();
    final lines = <String>[
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//QuotaPulse//Quota Reset Calendar//EN',
      'CALSCALE:GREGORIAN',
      'METHOD:PUBLISH',
      'X-WR-CALNAME:${escapeText(calendarName)}',
    ];

    for (final entry in entries) {
      final start = entry.resetAtUtc.toUtc();
      final end = start.add(entry.duration);
      lines.add('BEGIN:VEVENT');
      lines.add('UID:${escapeText(entry.uid)}');
      lines.add('DTSTAMP:${formatUtcTimestamp(stamp)}');
      lines.add('DTSTART:${formatUtcTimestamp(start)}');
      lines.add('DTEND:${formatUtcTimestamp(end)}');
      lines.add('SUMMARY:${escapeText(entry.summary)}');
      if (entry.description != null && entry.description!.isNotEmpty) {
        lines.add('DESCRIPTION:${escapeText(entry.description!)}');
      }
      if (entry.url != null && entry.url!.trim().isNotEmpty) {
        lines.add('URL:${entry.url!.trim()}');
      }
      lines.add('END:VEVENT');
    }

    lines.add('END:VCALENDAR');
    final buffer = StringBuffer();
    for (final line in lines) {
      buffer.write(_foldLine(line));
      buffer.write(_crlf);
    }
    return buffer.toString();
  }

  static String escapeText(String value) {
    return value
        .replaceAll('\\', r'\\')
        .replaceAll('\r\n', r'\n')
        .replaceAll('\r', r'\n')
        .replaceAll('\n', r'\n')
        .replaceAll(';', r'\;')
        .replaceAll(',', r'\,');
  }

  static String formatUtcTimestamp(DateTime dtUtc) {
    final utc = dtUtc.toUtc();
    String p2(int n) => n.toString().padLeft(2, '0');
    String p4(int n) => n.toString().padLeft(4, '0');
    return '${p4(utc.year)}${p2(utc.month)}${p2(utc.day)}'
        'T${p2(utc.hour)}${p2(utc.minute)}${p2(utc.second)}Z';
  }

  static String _foldLine(String line) {
    if (utf8.encode(line).length <= _maxLineOctets) {
      return line;
    }
    final result = StringBuffer();
    var currentOctets = 0;
    var firstChunk = true;

    for (final rune in line.runes) {
      final char = String.fromCharCode(rune);
      final charOctets = utf8.encode(char).length;
      final limit = firstChunk ? _maxLineOctets : _maxLineOctets - 1;
      if (currentOctets + charOctets > limit && currentOctets > 0) {
        result.write('$_crlf ');
        currentOctets = 0;
        firstChunk = false;
      }
      result.write(char);
      currentOctets += charOctets;
    }
    return result.toString();
  }
}
