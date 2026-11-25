// Mirrors Ratings.format (Groups.kt): Math.round(avg * 10) / 10.0, then r.toLong().toString() or r.toString().
public class RatingsFmt {
    static String format(double avg) {
        double r = Math.round(avg * 10) / 10.0;
        return (r % 1.0 == 0.0) ? Long.toString((long) r) : Double.toString(r);
    }

    public static void main(String[] args) {
        double[] xs = {13.0 / 3, 4.25, 4.35, 4.95, 4.05, 1.0, 5.0, 2.5, 14.0 / 3, 11.0 / 3, 3.45, 0.05, 1.15, 2.675};
        for (double x : xs) System.out.println(Double.toString(x) + " -> " + format(x));
    }
}
