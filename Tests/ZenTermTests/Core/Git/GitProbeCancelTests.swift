import Testing
import ZenTermTestSupport

// One serialized parent: each nested suite swaps the process-wide MachineCommand runner and git availability check.
@Suite(.leakChecked, .serialized)
enum GitProbeCancelTests {}
