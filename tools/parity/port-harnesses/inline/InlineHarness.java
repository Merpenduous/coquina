// Runs the real Kotlin InlineAmounts (compiled read-only into ../harness/out with kotlinc 2.4.21) over corpus.json and
// writes the expected values for the Dart parity test. ASCII-only source: special characters come from the corpus.
import digital.bluegrass.coquina.domain.RecipeDraft;
import digital.bluegrass.coquina.domain.cooking.InlineAmount;
import digital.bluegrass.coquina.domain.cooking.InlineAmounts;
import digital.bluegrass.coquina.domain.cooking.InlineEdit;
import digital.bluegrass.coquina.domain.cooking.InlineStep;
import digital.bluegrass.coquina.domain.model.Ingredient;
import digital.bluegrass.coquina.domain.model.UnitSystem;
import digital.bluegrass.coquina.domain.parse.IngredientParser;
import digital.bluegrass.coquina.domain.parse.PasteSplitter;
import kotlinx.serialization.json.*;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

public class InlineHarness {
    static final char BS = (char) 92;

    static String q(String s) {
        if (s == null) return "null";
        StringBuilder b = new StringBuilder("\"");
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '"') b.append(BS).append('"');
            else if (c == BS) b.append(BS).append(BS);
            else if (c < 0x20 || c >= 0x7F) b.append(BS).append('u').append(String.format("%04X", (int) c));
            else b.append(c);
        }
        return b.append('"').toString();
    }

    static String str(JsonElement e) {
        if (e == null || e instanceof JsonNull) return null;
        return ((JsonPrimitive) e).getContent();
    }

    record Case(String step, List<String[]> lines, String factor, String system, String section, String origin) {}

    public static void main(String[] args) throws Exception {
        JsonObject corpus = (JsonObject) Json.Default.parseToJsonElement(Files.readString(Path.of(args[0]), StandardCharsets.UTF_8));
        List<Case> cases = new ArrayList<>();
        for (JsonElement ce : (JsonArray) corpus.get("cases")) {
            JsonObject o = (JsonObject) ce;
            List<String[]> lines = new ArrayList<>();
            for (JsonElement le : (JsonArray) o.get("lines")) {
                JsonArray a = (JsonArray) le;
                lines.add(new String[]{str(a.get(0)), str(a.get(1))});
            }
            cases.add(new Case(str(o.get("step")), lines, str(o.get("factor")), str(o.get("system")), str(o.get("section")), "case"));
        }
        int limit = Integer.parseInt(str(corpus.get("pasteLimit")));
        int pi = 0;
        for (JsonElement pe : (JsonArray) corpus.get("pastes")) {
            RecipeDraft d = PasteSplitter.INSTANCE.split(str(pe));
            List<String[]> lines = new ArrayList<>();
            for (String l : d.getIngredients()) lines.add(new String[]{l, null});
            int n = 0;
            for (String s : d.getSteps()) {
                if (n++ >= limit) break;
                boolean alt = (pi % 3) == 2;
                cases.add(new Case(s, lines, alt ? "2.0" : "1.0", alt ? "METRIC" : "US", null, "paste"));
            }
            pi++;
        }

        StringBuilder out = new StringBuilder("{\"jvm\":").append(q(System.getProperty("java.version")))
            .append(",\"cases\":[\n");
        int changed = 0;
        int unchangedStr = 0;
        // Ingredient lists repeat across cases: write each distinct list once and refer to it by index.
        java.util.LinkedHashMap<String, Integer> setIndex = new java.util.LinkedHashMap<>();
        List<String> setJson = new ArrayList<>();
        for (int ci = 0; ci < cases.size(); ci++) {
            Case c = cases.get(ci);
            List<Ingredient> ings = new ArrayList<>();
            for (String[] l : c.lines) ings.add(IngredientParser.INSTANCE.parse(l[0], l[1]));
            InlineStep r = InlineAmounts.INSTANCE.build(c.step, ings, Double.parseDouble(c.factor), UnitSystem.valueOf(c.system), c.section);
            if (ci > 0) out.append(",\n");
            StringBuilder lj = new StringBuilder("[");
            for (int k = 0; k < c.lines.size(); k++) {
                if (k > 0) lj.append(',');
                lj.append('[').append(q(c.lines.get(k)[0])).append(',').append(q(c.lines.get(k)[1])).append(']');
            }
            lj.append(']');
            Integer si = setIndex.get(lj.toString());
            if (si == null) { si = setJson.size(); setIndex.put(lj.toString(), si); setJson.add(lj.toString()); }
            out.append("{\"step\":").append(q(c.step)).append(",\"lines\":").append(si);
            out.append(",\"factor\":").append(q(c.factor)).append(",\"system\":").append(q(c.system))
                .append(",\"section\":").append(q(c.section));
            if (!r.getOriginal().equals(c.step)) out.append(",\"original\":").append(q(r.getOriginal()));
            out.append(",\"text\":").append(q(r.getText()));
            out.append(",\"amounts\":[");
            for (int k = 0; k < r.getAmounts().size(); k++) {
                InlineAmount a = r.getAmounts().get(k);
                if (k > 0) out.append(',');
                out.append('[').append(a.getStart()).append(',').append(a.getEnd()).append(',').append(a.getIngredientIndex()).append(']');
            }
            out.append("],\"edits\":[");
            for (int k = 0; k < r.getEdits().size(); k++) {
                InlineEdit e = r.getEdits().get(k);
                if (k > 0) out.append(',');
                out.append('[').append(e.getStart()).append(',').append(e.getEnd()).append(',').append(q(e.getReplacement())).append(']');
            }
            out.append(']');
            if (!r.getEdits().isEmpty()) {
                changed++;
                // mapOffset for every offset from -2 to length + 2.
                out.append(",\"offsets\":[");
                for (int o = -2; o <= c.step.length() + 2; o++) {
                    if (o > -2) out.append(',');
                    out.append(r.mapOffset(o));
                }
                out.append(']');
                if (changed % 4 == 1) out.append(",\"str\":").append(q(r.toString()));
            } else if (unchangedStr++ < 40) {
                out.append(",\"str\":").append(q(r.toString()));
            }
            out.append('}');
        }
        out.append("\n],\"lineSets\":[\n").append(String.join(",\n", setJson)).append("\n]}\n");
        Files.writeString(Path.of(args[1]), out.toString(), StandardCharsets.UTF_8);
        System.out.println(cases.size() + " cases, " + changed + " changed -> " + args[1]);
    }
}
