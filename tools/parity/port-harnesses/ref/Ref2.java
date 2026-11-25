import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.time.DayOfWeek;
import java.time.LocalDate;
import java.time.Month;
import java.time.format.TextStyle;
import java.util.Locale;

public class Ref2 {
    static String esc(String s) {
        StringBuilder b = new StringBuilder();
        for (char c : s.toCharArray()) {
            if (c < 0x20 || c > 0x7e) b.append(String.format("\\u%04X", (int) c)); else b.append(c);
        }
        return b.toString();
    }
    public static void main(String[] a) {
        StringBuilder sb = new StringBuilder();
        for (DayOfWeek d : DayOfWeek.values()) sb.append(d.getDisplayName(TextStyle.SHORT, Locale.US)).append(',');
        System.out.println("DOW " + sb);
        sb = new StringBuilder();
        for (Month m : Month.values()) sb.append(m.getDisplayName(TextStyle.SHORT, Locale.US)).append(',');
        System.out.println("MON " + sb);
        for (String s : new String[]{"salt & pepper", "jalapeño", "a*b-c_d.e~f!g'h(i)j", "50% off+more/x?y=z#", "🍅 tomato"})
            System.out.println("URL " + esc(s) + " -> " + URLEncoder.encode(s, StandardCharsets.UTF_8));
        for (String s : new String[]{"ΑΣ", "Σ", "ΑΣΑ", "ΑΣ.", "Α.Σ", "ΑΣ'", "ΑΣ1", "ΆΣ", "ΟΔΟΣ ΚΑΙ", "İİ", "ﬃ ß"}) {
            System.out.println("CASE " + esc(s) + " lower=" + esc(s.toLowerCase(Locale.ROOT)) + " upper=" + esc(s.toUpperCase(Locale.ROOT)));
        }
        System.out.println("LDSTR " + LocalDate.of(1, 1, 1) + " " + LocalDate.of(-1, 1, 1) + " " + LocalDate.of(10000, 1, 1) + " " + LocalDate.of(999, 12, 31));
        System.out.println("BLANK " + kotlin.text.StringsKt.isBlank("  \t") + " " + kotlin.text.StringsKt.isBlank("﻿") + " " + kotlin.text.StringsKt.isBlank(""));
        System.out.println("CONTAINSIC " + kotlin.text.StringsKt.contains("STRASSE", "stra", true) + " " + kotlin.text.StringsKt.startsWith("İstanbul", "i", true) + " " + kotlin.text.StringsKt.equals("K", "k", true));
    }
}
