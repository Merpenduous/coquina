import java.math.BigDecimal;
import java.math.RoundingMode;
import java.text.Normalizer;
import java.time.LocalDate;
import java.util.*;

// Prints JVM reference values for the Dart kotlin_compat tests. Read-only use of the Kotlin stdlib jar.
public class Ref {
    static String esc(String s) {
        StringBuilder b = new StringBuilder();
        for (char c : s.toCharArray()) {
            if (c < 0x20 || c > 0x7e) b.append(String.format("\\u%04X", (int) c)); else b.append(c);
        }
        return b.toString();
    }

    public static void main(String[] a) throws Exception {
        System.out.println("java.version=" + System.getProperty("java.version"));
        // ---- Random
        for (int seed : new int[]{1, 42, 0, -1, 123456789, Integer.MIN_VALUE}) {
            kotlin.random.Random r = kotlin.random.RandomKt.Random(seed);
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 5; i++) sb.append(r.nextInt()).append(',');
            System.out.println("Random(" + seed + ").nextInt() x5 = " + sb);
        }
        {
            kotlin.random.Random r = kotlin.random.RandomKt.Random(42);
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 10; i++) sb.append(r.nextInt(10)).append(',');
            System.out.println("Random(42).nextInt(10) x10 = " + sb);
        }
        {
            kotlin.random.Random r = kotlin.random.RandomKt.Random(7);
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 8; i++) sb.append(r.nextInt(16)).append(',');
            System.out.println("Random(7).nextInt(16) x8 = " + sb);
        }
        {
            kotlin.random.Random r = kotlin.random.RandomKt.Random(5);
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 6; i++) sb.append(r.nextInt(-3, 17)).append(',');
            System.out.println("Random(5).nextInt(-3,17) x6 = " + sb);
        }
        {
            kotlin.random.Random r = kotlin.random.RandomKt.Random(9);
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 4; i++) sb.append(r.nextInt(Integer.MIN_VALUE, Integer.MAX_VALUE)).append(',');
            System.out.println("Random(9).nextInt(MIN,MAX) x4 = " + sb);
        }
        {
            kotlin.random.Random r = kotlin.random.RandomKt.Random(3);
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 4; i++) sb.append(r.nextDouble()).append(',');
            System.out.println("Random(3).nextDouble() x4 = " + sb);
        }
        {
            kotlin.random.Random r = kotlin.random.RandomKt.Random(11);
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 3; i++) sb.append(r.nextLong()).append(',');
            for (int i = 0; i < 6; i++) sb.append(r.nextBoolean()).append(',');
            System.out.println("Random(11).nextLong() x3, nextBoolean() x6 = " + sb);
        }
        {
            kotlin.random.Random r = kotlin.random.RandomKt.Random(1000);
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 5; i++) sb.append(r.nextInt(1000000007)).append(',');
            System.out.println("Random(1000).nextInt(1000000007) x5 = " + sb);
        }
        for (int seed : new int[]{1, 42}) {
            List<Integer> l = new ArrayList<>();
            for (int i = 0; i < 10; i++) l.add(i);
            System.out.println("(0..9).shuffled(Random(" + seed + ")) = " + kotlin.collections.CollectionsKt.shuffled(l, kotlin.random.RandomKt.Random(seed)));
        }
        {
            List<String> l = Arrays.asList("a", "b", "c", "d", "e");
            kotlin.random.Random r = kotlin.random.RandomKt.Random(1);
            System.out.println("abcde.shuffled(Random(1)) twice = " + kotlin.collections.CollectionsKt.shuffled(l, r) + " " + kotlin.collections.CollectionsKt.shuffled(l, r));
        }
        // ---- Double.toString
        double[] ds = {0.0, -0.0, 1.0, 100.0, 0.001, 0.0001, 1.0E-4, 1.0E7, 9999999.0, 1.0E-3, 12345.678, 1.5, -2.25, 0.1, 0.30000000000000004,
                1.0 / 3, 2.0 / 3, 123456789.0, 1.0E21, 1.0E22, 1.0E23, 2.0E23, Double.MIN_VALUE, 2 * Double.MIN_VALUE, Double.MAX_VALUE, 4.35, 0.66, 0.33,
                1e-7, 1.2345e-5, 9.999999999999999E22, 1.0E100, 5.0E-324, 3.0, 1234567.0, 12345678.0, 0.00123, -0.0005, 1.005, 2.675, 1.0E15, 1.0E16, 1.7976931348623157E308,
                Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY, 2.2250738585072014E-308, 4.9E-322};
        for (double d : ds) System.out.println("D " + Double.doubleToRawLongBits(d) + " " + Double.toString(d));
        // ---- BigDecimal
        Object[][] bd = {{1.005, 2}, {2.675, 2}, {1.0, 2}, {0.125, 2}, {0.135, 2}, {-1.005, 2}, {-0.004, 2}, {-0.005, 2}, {-0.0, 2}, {0.0, 0},
                {1.0E-4, 3}, {1.0E-4, 4}, {5.0E-5, 4}, {1.0E7, 2}, {12345678.9, 0}, {0.5, 0}, {1.5, 0}, {2.5, 0}, {-2.5, 0}, {0.3333333333333333, 2}, {99.995, 2}, {9.995, 2}, {4.35, 1},
                {0.1 + 0.2, 2}, {1.2345E-5, 6}, {123.0, 3}, {0.06999999999999999, 2}, {1.0E21, 1}, {1.25, 1}, {1.35, 1}};
        for (Object[] p : bd) {
            double v = (Double) p[0];
            int s = (Integer) p[1];
            BigDecimal b = BigDecimal.valueOf(v).setScale(s, RoundingMode.HALF_UP);
            System.out.println("BD " + Double.toString(v) + " " + s + " -> " + b.toPlainString() + " | strip " + b.stripTrailingZeros().toPlainString() + " | toDouble " + b.doubleValue());
        }
        // ---- hashCode
        for (String s : new String[]{"hello", "", "Roasted Tomato Basil Soup", "jalapeño", "😀", "polygenelubricants", "a", "Aa", "BB", "sample-tomato-soup", "my-box"})
            System.out.println("H " + esc(s) + " " + s.hashCode());
        // ---- round
        double[] rs = {2.5, -2.5, 0.5, -0.5, 1.5, -1.5, 0.49999999999999994, -0.49999999999999994, 2.4999999999999996, 1e20, -1e20, 3e9, -3e9, 4503599627370497.0, -4503599627370497.0, 0.0, -0.0, Double.NaN, 1.0E19, -1.0E19, 2147483647.5, -2147483648.5};
        for (double d : rs) {
            String ri;
            try { ri = String.valueOf(kotlin.math.MathKt.roundToInt(d)); } catch (Exception e) { ri = e.getClass().getSimpleName(); }
            String rl;
            try { rl = String.valueOf(kotlin.math.MathKt.roundToLong(d)); } catch (Exception e) { rl = e.getClass().getSimpleName(); }
            System.out.println("R " + d + " Math.round=" + Math.round(d) + " roundToInt=" + ri + " roundToLong=" + rl + " toInt=" + (int) d + " toLong=" + (long) d);
        }
        // ---- chars
        int[] cs = {'a', 'Z', '5', '_', ' ', '\t', 0x0B, 0x1C, 0x1F, 0x85, 0xA0, 0x1680, 0x2007, 0x200B, 0x2028, 0x202F, 0x3000, 0xFEFF, 0x180E, 0xE9, 0xC9, 0xDF, 0x130, 0x131,
                0x3C2, 0x3A3, 0x2160, 0x2170, 0x24B6, 0x24D0, 0x2C5, 0x1C5, 0x660, 0xFF15, 0x2155, 0xB2, 0x1F3, 0x1F2, 0x1F1, 0x1FB3, 0x1FBC, 0x10D0, 0x1C90, 0xD83D, 0xDE00,
                0x0301, 0x02B0, 0x00AA, 0x4E2D, 0xAA, 0x345, 0x149, 0xFB01, 0x1E9E, 0x212A, 0x2126, 0x3A9, 0x1D2C, 0xA7AE};
        for (int c : cs) {
            char ch = (char) c;
            boolean kws = Character.isWhitespace(ch) || Character.isSpaceChar(ch);
            System.out.println(String.format("C %04X L=%b D=%b LD=%b WS=%b U=%b Lo=%b up=%04X lo=%04X", c, Character.isLetter(ch), Character.isDigit(ch), Character.isLetterOrDigit(ch), kws,
                    Character.isUpperCase(ch), Character.isLowerCase(ch), (int) Character.toUpperCase(ch), (int) Character.toLowerCase(ch)));
        }
        // ---- strings
        for (String s : new String[]{"İstanbul", "STRASSE ß", "ΟΔΟΣ ΟΔΟΣ", "ﬁne", "ẞ", "JalapeÑo", "ǅ", "ŉ"}) {
            System.out.println("S " + esc(s) + " lower=" + esc(s.toLowerCase(Locale.ROOT)) + " upper=" + esc(s.toUpperCase(Locale.ROOT)));
        }
        System.out.println("EQIC ss/ß " + "ss".equalsIgnoreCase("ß") + " İ/i " + "İ".equalsIgnoreCase("i") + " ı/I " + "ı".equalsIgnoreCase("I")
                + " K/kelvin " + "k".equalsIgnoreCase("K") + " σ/ς " + "σ".equalsIgnoreCase("ς") + " İ/ı " + "İ".equalsIgnoreCase("ı"));
        System.out.println("TRIM [" + esc(kotlin.text.StringsKt.trim((CharSequence) "\u0085\u001C a ﻿　 ").toString()) + "]");
        // ---- NFD
        for (String s : new String[]{"jalapeño", "sauté", "İstanbul", "ﬁ", "Å", "한", "ẛ̣", "\uD800x", "café crème brûlée"})
            System.out.println("NFD " + esc(s) + " -> " + esc(Normalizer.normalize(s, Normalizer.Form.NFD)));
        // ---- LocalDate
        for (String s : new String[]{"1970-01-01", "2026-11-24", "1969-12-31", "2000-02-29", "1900-03-01", "0001-01-01", "2024-03-10", "2038-01-19"}) {
            LocalDate d = LocalDate.parse(s);
            System.out.println("LD " + s + " epochDay=" + d.toEpochDay() + " dow=" + d.getDayOfWeek().getValue());
        }
        System.out.println("LD ofEpochDay(20000)=" + LocalDate.ofEpochDay(20000) + " ofEpochDay(-1)=" + LocalDate.ofEpochDay(-1) + " ofEpochDay(-719162)=" + LocalDate.ofEpochDay(-719162));
        // ---- kotlinx JSON number strictness
        kotlinx.serialization.json.Json json = kotlinx.serialization.json.Json.Default;
        String[] intIns = {"4", "4.0", "\"4\"", "4e0", "1e3", "3000000000", "-0", "null", "true"};
        for (String in : intIns) {
            String out;
            try { out = String.valueOf(json.decodeFromString(kotlinx.serialization.internal.IntSerializer.INSTANCE, in)); } catch (Exception e) { out = "ERR " + e.getClass().getSimpleName(); }
            String outL;
            try { outL = String.valueOf(json.decodeFromString(kotlinx.serialization.internal.LongSerializer.INSTANCE, in)); } catch (Exception e) { outL = "ERR " + e.getClass().getSimpleName(); }
            String outD;
            try { outD = String.valueOf(json.decodeFromString(kotlinx.serialization.internal.DoubleSerializer.INSTANCE, in)); } catch (Exception e) { outD = "ERR " + e.getClass().getSimpleName(); }
            String outB;
            try { outB = String.valueOf(json.decodeFromString(kotlinx.serialization.internal.BooleanSerializer.INSTANCE, in)); } catch (Exception e) { outB = "ERR " + e.getClass().getSimpleName(); }
            String outS;
            try { outS = String.valueOf(json.decodeFromString(kotlinx.serialization.internal.StringSerializer.INSTANCE, in)); } catch (Exception e) { outS = "ERR " + e.getClass().getSimpleName(); }
            System.out.println("JSON " + in + " int=" + out + " long=" + outL + " double=" + outD + " bool=" + outB + " string=" + outS);
        }
        for (String in : new String[]{"\"true\"", "\"false\"", "TRUE"}) {
            String outB;
            try { outB = String.valueOf(json.decodeFromString(kotlinx.serialization.internal.BooleanSerializer.INSTANCE, in)); } catch (Exception e) { outB = "ERR " + e.getClass().getSimpleName(); }
            System.out.println("JSON " + in + " bool=" + outB);
        }
        // tree decoding (Firestore path decodes a JsonElement)
        for (String in : new String[]{"4.0", "\"4\"", "4"}) {
            kotlinx.serialization.json.JsonElement el = json.parseToJsonElement(in);
            String out;
            try { out = String.valueOf(json.decodeFromJsonElement(kotlinx.serialization.internal.IntSerializer.INSTANCE, el)); } catch (Exception e) { out = "ERR " + e.getClass().getSimpleName(); }
            System.out.println("JSONTREE " + in + " int=" + out);
        }
        // encoding: doubles and strings as kotlinx prints them
        for (double d : new double[]{1.0, 1.0E7, 1.0E-4, 0.5, -0.0, 100.0}) {
            System.out.println("JENC " + json.encodeToString(kotlinx.serialization.internal.DoubleSerializer.INSTANCE, d));
        }
        System.out.println("JENCS " + esc(json.encodeToString(kotlinx.serialization.internal.StringSerializer.INSTANCE, "a\"b\\c\n\t\u0001\u001f/é \uD800\u007f")));
        System.out.println("JTOSTR " + esc(json.parseToJsonElement("{\"a\":1.0E7,\"b\":\"x\",\"c\":[1,2.5,null,true]}").toString()));
    }
}
