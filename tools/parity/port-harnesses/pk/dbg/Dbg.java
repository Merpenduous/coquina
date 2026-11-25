import digital.bluegrass.coquina.domain.grocery.GroceryMerger;
import digital.bluegrass.coquina.domain.model.*;
import java.util.List;
public class Dbg {
    public static void main(String[] a) {
        Ingredient raw = new Ingredient("eggs", null, null, null, "eggs", null, null);
        Recipe r = new Recipe("R", "R", "", null, null, null, null, null, null, null, null, null, List.of(raw), List.of(), List.of(),
            List.of(), List.of(), false, null, null, "my-box", 0, 0L, 0L);
        try { System.out.println(GroceryMerger.INSTANCE.fromRecipe(r, 1.0, null)); } catch (Throwable t) { t.printStackTrace(); }
    }
}
