import java.io.*;
import java.util.Locale;

// Dumps per-character JVM facts for every BMP code unit and per-code-point String case mappings.
public class Dump {
    static String hex(String s) {
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < s.length(); ) {
            int cp = s.codePointAt(i);
            if (b.length() > 0) b.append(' ');
            b.append(Integer.toHexString(cp));
            i += Character.charCount(cp);
        }
        return b.toString();
    }

    public static void main(String[] a) throws Exception {
        try (PrintWriter w = new PrintWriter(new BufferedWriter(new OutputStreamWriter(new FileOutputStream(a[0]), "UTF-8")))) {
            for (int c = 0; c <= 0xFFFF; c++) {
                char ch = (char) c;
                boolean ws = Character.isWhitespace(ch) || Character.isSpaceChar(ch);
                w.println("c " + Integer.toHexString(c) + " " + (Character.isLetter(ch) ? 1 : 0) + (Character.isDigit(ch) ? 1 : 0)
                        + (Character.isLetterOrDigit(ch) ? 1 : 0) + (ws ? 1 : 0) + (Character.isUpperCase(ch) ? 1 : 0) + (Character.isLowerCase(ch) ? 1 : 0)
                        + " " + Integer.toHexString(Character.toUpperCase(ch)) + " " + Integer.toHexString(Character.toLowerCase(ch)));
            }
            for (int cp = 0; cp <= 0x10FFFF; cp++) {
                if (cp >= 0xD800 && cp <= 0xDFFF) continue;
                String s = new String(Character.toChars(cp));
                String lo = s.toLowerCase(Locale.ROOT), up = s.toUpperCase(Locale.ROOT);
                if (!lo.equals(s) || !up.equals(s)) w.println("s " + Integer.toHexString(cp) + " " + hex(lo).replace(' ', '_') + " " + hex(up).replace(' ', '_'));
            }
        }
    }
}
