// ЛОКАЛИЗАЦИЯ
// Строки интерфейса пишутся парами: русская и английская. Текущий язык
// хранится в настройках и применяется здесь — так перевод работает и в
// обычных экранах, и в диалогах, и в оверлеях, где нет BuildContext.
class L10n {
  L10n._();

  static bool _english = false;

  static bool get english => _english;

  static void useEnglish(bool value) {
    _english = value;
  }

  // t("Играть", "Play") — вернёт строку на текущем языке.
  static String t(String ru, String en) => _english ? en : ru;

  // «5 треков» / «5 tracks»: в английском форма меняется только на единице.
  static String tracks(int count) {
    if (!_english) return "$count трек(ов)";
    return count == 1 ? "1 track" : "$count tracks";
  }

  // «10 мин» / «10 min» — таймер сна.
  static String minutes(int count) => _english ? "$count min" : "$count мин";

  // «10 с» / «10 s» — шаг перемотки и прочие секунды.
  static String seconds(int count) => _english ? "$count s" : "$count с";
}
