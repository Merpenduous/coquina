import java.util.regex.*;

public class Wb {
    static String esc(String s) {
        StringBuilder b = new StringBuilder();
        for (char c : s.toCharArray()) {
            if (c < 0x20 || c > 0x7e) b.append(String.format("\\u%04X", (int) c)); else b.append(c);
        }
        return b.toString();
    }
    public static void main(String[] a) {
        String[] ins = {"café x", "é́x", "_́a", "á́b", " ́a", "1́", "café", "a-b c_d", "xéy", "́", "𝐀a", "naïve näive", "a‍b"};
        Pattern p = Pattern.compile("\\b");
        for (String s : ins) {
            Matcher m = p.matcher(s);
            StringBuilder sb = new StringBuilder();
            while (m.find()) sb.append(m.start()).append(',');
            System.out.println("WB " + esc(s) + " -> " + sb);
        }
        Pattern d = Pattern.compile("$");
        for (String s : new String[]{"ab", "ab\n", "ab\r\n", "ab\r", "ab\u0085", "ab ", "ab\n\n", "a\nb"}) {
            Matcher m = d.matcher(s);
            StringBuilder sb = new StringBuilder();
            while (m.find()) sb.append(m.start()).append(',');
            System.out.println("DOLLAR " + esc(s) + " -> " + sb);
        }
    }
}
