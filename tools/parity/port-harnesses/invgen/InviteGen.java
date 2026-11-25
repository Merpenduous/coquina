// Mirrors InviteCodes.generate(Random(42)) x 500 (Groups.kt) on kotlin-stdlib, to get reference codes.
public class InviteGen {
    public static void main(String[] args) {
        String alphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
        kotlin.random.Random r = kotlin.random.RandomKt.Random(42);
        StringBuilder all = new StringBuilder();
        for (int i = 0; i < 500; i++) {
            StringBuilder sb = new StringBuilder(8);
            for (int j = 0; j < 8; j++) sb.append(alphabet.charAt(r.nextInt(alphabet.length())));
            String c = sb.toString();
            if (i < 5 || i == 499) System.out.println(i + " " + c);
            all.append(c);
        }
        System.out.println("hash " + all.toString().hashCode());
        System.out.println("java " + System.getProperty("java.version"));
    }
}
