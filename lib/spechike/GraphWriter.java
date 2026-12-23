import java.io.IOException;
import java.io.UncheckedIOException;
import tlc2.TLC;
import tlc2.module.Json;
import tlc2.output.EC;
import tlc2.tool.Action;
import tlc2.tool.TLCState;
import tlc2.tool.impl.ModelConfig;
import tlc2.util.StateWriter;
import tlc2.value.impl.RecordValue;
import util.SimpleFilenameToStream;

public class GraphWriter extends StateWriter {
    private long rows;

    public static void main(String[] args) throws IOException {
        TLC tlc = new TLC();
        if (!tlc.handleParameters(args)) System.exit(1);
        tlc.setResolver(new SimpleFilenameToStream());
        ModelConfig config = new ModelConfig("model.cfg", tlc.getResolver());
        config.parse();
        if (!config.getView().isEmpty() || !config.getSymmetry().isEmpty()) {
            throw new IllegalArgumentException("Graph capture requires disabling VIEW and SYMMETRY");
        }
        tlc.setStateWriter(new GraphWriter());
        System.exit(EC.ExitStatus.errorConstantToExitStatus(tlc.process()));
    }

    GraphWriter() throws IOException {
        super("graph.ndjson");
    }

    private static String json(RecordValue value) {
        try {
            return Json.toJson(value).val.toString();
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    @Override
    public synchronized void writeState(TLCState state) {
        writer.println("[" + state.fingerPrint() + "," + json(new RecordValue(state)) + "]");
        rows++;
    }

    @Override
    public void writeState(TLCState from, TLCState to, short flags, Visualization visualization) {
        // TLC's synthetic liveness stutters are not initial states. Explicit loops carry an Action.
    }

    @Override
    public synchronized void writeState(TLCState from, TLCState to, short flags, Action action) {
        writer.println("[" + from.fingerPrint() + "," + json(new RecordValue(action))
                + "," + to.fingerPrint() + "," + json(new RecordValue(to)) + "]");
        rows++;
    }

    @Override
    public synchronized void close() {
        writer.println(rows);
        super.close();
        if (writer.checkError()) throw new IllegalStateException("Failed writing TLC graph");
    }
}
