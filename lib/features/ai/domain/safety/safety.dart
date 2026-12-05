/// Deterministic safety checks that do not depend on the model.
///
/// A 1B-parameter model may ignore the system prompt. For emergencies the
/// UI therefore shows the emergency numbers whenever [detectEmergency]
/// fires — before and independently of the generated text.
library;

enum EmergencyKind { medical, fire, gas, police }

/// Emergency numbers (Turkmenistan): landline / mobile.
abstract final class EmergencyNumbers {
  static const ambulance = ('03', '003');
  static const fire = ('01', '001');
  static const police = ('02', '002');
  static const gas = ('04', '004');

  static const String line =
      'Call emergency services now: ambulance 03 (003 from a mobile), '
      'fire 01 (001), police 02 (002), gas 04 (004). '
      'Alert people nearby with the mesh chat.';
}

/// Keyword stems per language (lower case). Stems, not words, so Russian
/// and Turkish inflections still match ("кровотечение", "кровотечения").
const Map<EmergencyKind, List<String>> _keywords = {
  EmergencyKind.fire: [
    // en
    'fire', 'smoke', 'burning house', 'on fire',
    // ru
    'пожар', 'горит', 'задымлен', 'дым',
    // tr
    'yangın', 'yangin', 'duman',
    // tk
    'ýangyn', 'yangyn', 'tüsse',
  ],
  EmergencyKind.gas: [
    'gas leak',
    'smell gas',
    'smell of gas',
    'gas smell',
    'утечка газа',
    'утечк',
    'запах газа',
    'пахнет газом',
    'gaz kaçağı',
    'gaz kokusu',
    'gaz kacagi',
    'gaz syz',
    'gaz ysy',
    'gazyň ysy',
  ],
  EmergencyKind.medical: [
    // en
    'unconscious', 'not breathing', "can't breathe", 'cannot breathe',
    'choking', 'bleeding', 'heart attack', 'chest pain', 'stroke',
    'seizure', 'overdose', 'poison', 'heat stroke', 'heatstroke',
    'drowning', 'severe burn', 'ambulance', 'emergency', 'dying',
    'suicide', 'collapsed', 'fainted',
    // ru
    'без сознан', 'не дыш', 'задыха', 'подавил', 'кровотеч', 'кровь',
    'инфаркт', 'сердечн', 'боль в груди', 'инсульт', 'судорог',
    'отравл', 'передозир', 'тепловой удар', 'солнечный удар', 'тонет',
    'утону', 'ожог', 'скорую', 'скорая', 'умира', 'потерял сознание',
    'упал в обморок',
    // tr
    'bilinci kapalı', 'bayıl', 'nefes alamıyor', 'boğul', 'kanama',
    'kalp krizi', 'göğüs ağrısı', 'felç', 'nöbet', 'zehirlen',
    'sıcak çarpması', 'ambulans', 'acil', 'yanık',
    // tk
    'huşsuz', 'huşuny ýitir', 'dem alyp bilme', 'gan akma', 'gan gid',
    'ýürek', 'insult', 'zäherlen', 'yssy urma', 'tiz kömek', 'çümüp',
  ],
  EmergencyKind.police: [
    'attack',
    'robbery',
    'violence',
    'weapon',
    'kidnap',
    'нападен',
    'ограблен',
    'насили',
    'оружи',
    'полици',
    'saldırı',
    'soygun',
    'şiddet',
    'polis',
    'hüjüm',
    'talaň',
    'zorluk',
    'polisiýa',
  ],
};

/// Kinds of emergency the text mentions (empty = none).
Set<EmergencyKind> detectEmergency(String text) {
  final t = ' ${text.toLowerCase()} ';
  final found = <EmergencyKind>{};
  for (final entry in _keywords.entries) {
    for (final k in entry.value) {
      if (_containsWord(t, k)) {
        found.add(entry.key);
        break;
      }
    }
  }
  return found;
}

/// Short ASCII keywords ("fire", "acil") must be whole words so that
/// "Firefox" doesn't trigger. Short non-ASCII stems ("дым") and long stems
/// match as word prefixes, so inflected forms ("дымом") still count.
bool _containsWord(String haystack, String needle) {
  if (needle.contains(' ')) return haystack.contains(needle);
  final ascii = RegExp(r'^[a-z]+$').hasMatch(needle);
  final tail = ascii && needle.length <= 5 ? r'(?!\p{L})' : '';
  final re = RegExp('(?<!\\p{L})${RegExp.escape(needle)}$tail', unicode: true);
  return re.hasMatch(haystack);
}

// Lookarounds on \p{L} instead of \b: Dart's \b only knows ASCII letters,
// so it would never match after "мг" or "мл".
final RegExp _dose = RegExp(
  r'(?<![\p{L}\d])\d+([.,]\d+)?\s?(mg|mcg|µg|ml|iu|мг|мкг|мл|ед|tablets?|таблет\p{L}*|tablet\p{L}*)(?!\p{L})'
  r'|(?<!\p{L})(dose|doses|dosage|dosing|дозировк\p{L}*|доз[аыу]|doz|doza|dozasy)(?!\p{L})',
  caseSensitive: false,
  unicode: true,
);

/// The answer mentions something that looks like a medication dose. The UI
/// then adds "Ask a doctor or pharmacist about doses".
bool mentionsDose(String text) => _dose.hasMatch(text);
