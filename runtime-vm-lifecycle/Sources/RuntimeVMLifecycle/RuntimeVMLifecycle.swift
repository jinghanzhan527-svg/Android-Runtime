import Foundation
import Dispatch
import CRuntimeVMLifecycle
import RuntimeVMConfig

public enum VMLifecycleState: Sendable {
    case idle, starting, paused, running, pausing, resuming
    case shutdownPending, forcePending, stopping, cleaning, stopped, failed
}
public enum VMControl: Sendable { case pause, resume, shutdown, forceStop }
public struct VMStatus: Sendable {
    public let state: VMLifecycleState
    public let revision: UInt64
    public let lastError: Int32
    public let exitStatus: Int32
    public let forced: Bool
}
public enum VMLifecycleError: Error { case allocation, rejected(Int32) }
public typealias NativeVMBackend = @convention(c) (
    OpaquePointer?, Int32, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32

/// Owns one launch. The queue retains the session and prepared launch
/// until the native worker has returned from cleanup.
public final class RuntimeVMSession: @unchecked Sendable {
    private let session: OpaquePointer
    private let queue = DispatchQueue(label: "runtime.vm.lifecycle", qos: .userInitiated)
    public init() throws {
        guard let s = rvl_create() else { throw VMLifecycleError.allocation }
        session = s
    }
    deinit { precondition(rvl_destroy(session) == 0) }

    public var status: VMStatus {
        let v = rvl_read(session)
        let state: VMLifecycleState
        switch v.state {
        case RVL_IDLE: state = .idle
        case RVL_STARTING: state = .starting
        case RVL_PAUSED: state = .paused
        case RVL_RUNNING: state = .running
        case RVL_PAUSING: state = .pausing
        case RVL_RESUMING: state = .resuming
        case RVL_SHUTDOWN_PENDING: state = .shutdownPending
        case RVL_FORCE_PENDING: state = .forcePending
        case RVL_STOPPING: state = .stopping
        case RVL_CLEANING: state = .cleaning
        case RVL_STOPPED: state = .stopped
        default: state = .failed
        }
        return VMStatus(state: state, revision: v.revision,
                        lastError: v.last_error, exitStatus: v.exit_status,
                        forced: v.forced != 0)
    }

    /// Backend is supplied by the app's linked QEMU adapter.
    /// No UI thread invokes QEMU. No automatic restart or force-stop.
    public func start(_ launch: any RuntimeLaunchArguments, backend: @escaping NativeVMBackend) throws {
        let rc = rvl_begin(session)
        guard rc == 0 else { throw VMLifecycleError.rejected(rc) }
        queue.async { [self, launch] in
            do {
                let result = try launch.withArguments { argc, argv in
                    rvl_run(session, argc, argv, backend)
                }
                // Only acts if invalid input rejected the run before claiming it.
                if result != 0 { _ = rvl_cancel_start(session, result > 0 ? result : 5) }
            } catch {
                _ = rvl_cancel_start(session, 22)
            }
        }
    }
    public func request(_ command: VMControl) throws {
        let cmd: rvl_command
        switch command {
        case .pause: cmd = RVL_PAUSE
        case .resume: cmd = RVL_RESUME
        case .shutdown: cmd = RVL_SHUTDOWN
        case .forceStop: cmd = RVL_FORCE_STOP
        }
        let rc = rvl_request(session, cmd)
        guard rc == 0 else { throw VMLifecycleError.rejected(rc) }
    }
}
