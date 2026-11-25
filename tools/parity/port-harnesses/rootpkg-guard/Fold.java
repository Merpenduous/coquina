import java.util.regex.Pattern;

/** Which non-ASCII code points match an ASCII letter under Kotlin's IGNORE_CASE (CASE_INSENSITIVE | UNICODE_CASE). */
public class Fold {
    public static void main(String[] args) {
        for (char p = 'a'; p <= 'z'; p++) {
            Pattern single = Pattern.compile(String.valueOf(p), Pattern.CASE_INSENSITIVE | Pattern.UNICODE_CASE);
            Pattern range = Pattern.compile("[a-z]", Pattern.CASE_INSENSITIVE | Pattern.UNICODE_CASE);
            StringBuilder sb = new StringBuilder();
            for (int c = 0x80; c <= 0x10FFFF; c++) {
                if (c >= 0xD800 && c <= 0xDFFF) continue;
                String s = new String(Character.toChars(c));
                if (single.matcher(s).matches()) sb.append(String.format(" U+%04X", c));
            }
            if (sb.length() > 0) System.out.println(p + ":" + sb);
        }
        Pattern range = Pattern.compile("[a-z]", Pattern.CASE_INSENSITIVE | Pattern.UNICODE_CASE);
        Pattern hex = Pattern.compile("[0-9a-f]", Pattern.CASE_INSENSITIVE | Pattern.UNICODE_CASE);
        StringBuilder r = new StringBuilder(), h = new StringBuilder();
        for (int c = 0x80; c <= 0x10FFFF; c++) {
            if (c >= 0xD800 && c <= 0xDFFF) continue;
            String s = new String(Character.toChars(c));
            if (range.matcher(s).matches()) r.append(String.format(" U+%04X", c));
            if (hex.matcher(s).matches()) h.append(String.format(" U+%04X", c));
        }
        System.out.println("[a-z]:" + r);
        System.out.println("[0-9a-f]:" + h);
        // Kotlin's Regex really adds UNICODE_CASE:
        System.out.println("kotlin flags check skipped (see Harness)");
    }
}
