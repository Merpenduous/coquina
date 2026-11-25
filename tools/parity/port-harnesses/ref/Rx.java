import java.util.regex.*;

public class Rx {
    static boolean f(String re, String s) { return Pattern.compile(re).matcher(s).find(); }
    public static void main(String[] a) {
        System.out.println("b cafe: " + f("\\bcaf\\b", "café") + " b e-acute-combining: " + f("\\bcafe\\b", "café"));
        System.out.println("$ before final newline: " + f("foo$", "foo\n") + " before \\r\\n: " + f("foo$", "foo\r\n") + " before u2028: " + f("foo$", "foo ") + " before u0085: " + f("foo$", "foo\u0085"));
        System.out.println("(?i) e-acute: " + f("(?i)é", "É") + " (?i) k/kelvin: " + f("(?i)k", "K"));
        System.out.println("\\w e-acute: " + f("^\\w$", "é") + " \\d arabic: " + f("^\\d$", "٠") + " \\s nbsp: " + f("^\\s$", " ") + " \\s vt: " + f("^\\s$", "\u000b"));
        System.out.println(". u0085: " + f("^.$", "\u0085") + " . u2028: " + f("^.$", " "));
        System.out.println("replace: " + Pattern.compile("(\\d)\\s*-\\s*(\\d+/\\d+)").matcher("1 - 1/2").replaceAll("$1 $2") + " | " + Pattern.compile("(a)").matcher("xax").replaceAll("[\\$1 $1]"));
        System.out.println("split empty: " + new kotlin.text.Regex("").split("abc", 0) + " x*: " + new kotlin.text.Regex("x*").split("ab", 0) + " trailing: " + new kotlin.text.Regex(",").split(",a,,", 0));
        System.out.println("lines: " + kotlin.text.StringsKt.lines("a\nb\r\nc\rd\n") + " size=" + kotlin.text.StringsKt.lines("a\n").size() + " empty=" + kotlin.text.StringsKt.lines("").size());
        System.out.println("string split: " + kotlin.text.StringsKt.split("abc", new String[]{""}, false, 0) + " " + kotlin.text.StringsKt.split("a,b,", new String[]{","}, false, 0) + " " + kotlin.text.StringsKt.split("a, b", new String[]{", ", ","}, false, 0));
        System.out.println("Z+ : " + f("^\\p{Z}$", " ") + " [^\\s] nbsp: " + f("^[^\\s]$", " ") + " \\p{L}: " + f("^\\p{L}$", "é") + " \\p{IsAlphabetic} " + f("^\\p{IsAlphabetic}$", "Ⅰ"));
        System.out.println("(?i) ascii only? s/long-s: " + f("(?i)s", "ſ") + " (?iu): " + f("(?iu)s", "ſ") + " (?i)[a-z] with K kelvin: " + f("(?i)[a-z]", "K"));
    }
}
