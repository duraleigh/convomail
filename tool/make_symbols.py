# Writes lib/ui/theme/symbols.dart: for every Material picture the app uses,
# the matching one in Google's outlined set (Material Symbols), which is what
# the phone shows. Run again after using a new picture anywhere in lib/:
#   python tool/make_symbols.py <path to flutter>
import io, re, sys, glob
fl = sys.argv[1]
src = io.open(fl + '/packages/flutter/lib/src/material/icons.dart', encoding='utf-8').read()
flutter = {m.group(1): int(m.group(2), 16) for m in re.finditer(r"static const IconData (\w+) = IconData\(\s*0x([0-9a-f]+),\s*fontFamily: 'MaterialIcons'", src)}
sym = {}
for line in io.open('assets/fonts/MaterialSymbolsOutlined.codepoints', encoding='utf-8'):
    n, c = line.split()
    sym[n] = int(c, 16)
used = set()
for f in glob.glob('lib/**/*.dart', recursive=True):
    used |= set(re.findall(r'\bIcons\.([a-z0-9_]+)', io.open(f, encoding='utf-8').read()))
ALIAS = {
    'people_outline': 'group', 'people_alt': 'group', 'person_add_alt': 'person_add', 'notifications_none': 'notifications',
    'bookmark_border': 'bookmark', 'wb_sunny': 'sunny', 'nights_stay': 'bedtime', 'insert_drive_file': 'draft',
    'local_offer': 'sell', 'strikethrough_s': 'format_strikethrough', 'clear': 'close', 'radio_button_off': 'radio_button_unchecked',
    'do_not_disturb_on': 'do_not_disturb_on', 'drive_file_move_outline': 'drive_file_move', 'filter_alt': 'filter_alt',
    'system_update_alt': 'system_update_alt', 'alarm': 'alarm', 'snooze': 'schedule', 'volume_off': 'notifications_off',
    'adjust': 'adjust', 'audiotrack': 'music_note', 'photo_library': 'photo_library', 'devices_other': 'devices',
    'text_format': 'text_format', 'format_underlined': 'format_underlined', 'wb_twilight': 'wb_twilight',
    'edit_note': 'edit_note', 'hourglass_empty': 'hourglass_empty', 'send': 'send', 'power_settings_new': 'power_settings_new',
    'attach_file': 'attach_file', 'today': 'today',
}
# Drawn filled in: the ones that mean "on" or "chosen".
FILLED = {'star_rounded', 'push_pin', 'chat_bubble_rounded', 'today_rounded', 'space_dashboard_rounded', 'settings_rounded', 'check_circle_rounded', 'notifications_active', 'volume_off_rounded'}
def base(n):
    b = re.sub(r'_(rounded|outlined|sharp)$', '', n)
    if b in ALIAS: return ALIAS[b]
    b2 = re.sub(r'_outline$', '', b)
    if b2 in ALIAS: return ALIAS[b2]
    if b in sym: return b
    if b2 in sym: return b2
    return None
rows, miss = [], []
for n in sorted(used):
    if n not in flutter: miss.append(n + ' (not in Flutter)'); continue
    b = base(n)
    if b is None or b not in sym: miss.append(n); continue
    rows.append((n, flutter[n], b, sym[b], n in FILLED))
out = ["// Made by tool/make_symbols.py. Do not edit by hand.", "// ignore_for_file: constant_identifier_names, unreachable_switch_case", "import 'package:flutter/widgets.dart';", "", "const _f = 'MaterialSymbolsOutlined';", ""]
names = sorted({r[2]: r[3] for r in rows}.items())
for b, c in names:
    out.append("const IconData _%s = IconData(0x%x, fontFamily: _f);" % (b, c))
out += ["", "/// The outlined picture that stands in for a Material one on the phone;", "/// null when there is none, and the Material one is kept.", "IconData? symbolFor(IconData icon) {", "  if (icon.fontFamily != 'MaterialIcons') return null;", "  return switch (icon.codePoint) {"]
seen = set()
for n, fc, b, sc, filled in rows:
    if fc in seen: continue
    seen.add(fc)
    out.append("    0x%x => _%s, // %s" % (fc, b, n))
out += ["    _ => null,", "  };", "}", "", "/// Whether that picture is drawn filled in (a star that is on, a pin that is set).", "bool symbolFilled(IconData icon) => switch (icon.codePoint) {"]
fs = sorted({fc for n, fc, b, sc, filled in rows if filled})
out.append("      " + " || ".join("0x%x" % c for c in fs) + " => icon.fontFamily == 'MaterialIcons',")
out += ["      _ => false,", "    };", "", "/// Pictures the phone's own screens ask for by name.", "abstract final class Sym {"]
EXTRA = ['menu', 'edit', 'inbox', 'mark_email_unread', 'mark_email_read', 'archive', 'delete', 'schedule', 'check', 'check_circle', 'star', 'search', 'close', 'arrow_back', 'more_vert', 'attach_file', 'send', 'reply', 'reply_all', 'forward', 'expand_more', 'expand_less', 'tune', 'filter_list', 'today', 'adjust', 'chat_bubble', 'rss_feed', 'notifications_off', 'settings', 'download', 'mail', 'folder', 'auto_awesome', 'help', 'format_bold', 'format_italic', 'format_underlined', 'format_color_text', 'format_color_fill', 'format_list_bulleted', 'format_list_numbered', 'format_quote', 'format_clear', 'image', 'notes', 'undo', 'content_copy', 'push_pin', 'chevron_right', 'arrow_drop_down', 'grid_view', 'view_list', 'sync', 'add', 'account_circle', 'devices', 'palette', 'notifications', 'shield', 'group', 'contacts', 'calendar_month', 'info', 'sell', 'bedtime', 'music_note', 'hide_image', 'computer', 'smartphone', 'visibility', 'bolt', 'lightbulb', 'hourglass_top', 'flight_takeoff', 'event_available', 'local_shipping', 'receipt_long', 'password', 'calendar_today', 'refresh', 'schedule_send', 'emoji_emotions', 'person', 'label', 'draft', 'keyboard_return', 'arrow_upward', 'arrow_downward', 'backspace', 'done_all', 'block', 'merge', 'volume_off', 'sentiment_satisfied', 'mark_chat_read', 'link', 'open_in_new', 'error', 'event', 'hotel', 'directions_car', 'local_taxi', 'restaurant', 'confirmation_number', 'train', 'flight', 'check_box', 'check_box_outline_blank', 'radio_button_checked', 'radio_button_unchecked', 'logout', 'notifications_active', 'cloud_off', 'signal_cellular_off', 'wb_twilight', 'bug_report', 'key', 'text_fields', 'format_strikethrough', 'title', 'photo_library', 'description', 'picture_as_pdf', 'table_chart', 'slideshow', 'movie', 'folder_zip', 'unsubscribe', 'person_add', 'drive_file_rename_outline', 'expand_all', 'drafts']
for e in EXTRA:
    if e not in sym: miss.append(e + ' (extra, not in Symbols)'); continue
    out.append("  static const IconData %s = IconData(0x%x, fontFamily: _f);" % (e, sym[e]))
out.append("}")
io.open('lib/ui/theme/symbols.dart', 'w', encoding='utf-8', newline='\n').write("\n".join(out) + "\n")
print(len(rows), 'mapped;', 'missing:', miss)
