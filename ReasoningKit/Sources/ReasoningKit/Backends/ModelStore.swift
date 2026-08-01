import Foundation

/// Resolves on-disk locations of exported model artifacts (.aimodel /
/// .llmasset bundles). Artifacts are never committed (plan §2): they are
/// exported on the Mac and copied to the device / test host, cached under
/// Application Support. Every `.device` test gates on `isArtifactAvailable`
/// with a skip message naming the export command.
public enum ModelStore {
    /// Environment override for test hosts and CI: a directory containing
    /// one artifact bundle per backend, named `<BackendID rawValue>.<ext>`.
    public static let directoryOverrideVariable = "REASONINGKIT_MODEL_DIR"

    /// Bundle filename extensions Core AI exports produce.
    public static let artifactExtensions = ["aimodel", "llmasset"]

    /// The command that produces the artifact for `id` (real CLI, verified
    /// against apple/coreai-models): shown in skip messages and errors.
    public static func exportHint(for id: BackendID) -> String {
        switch id {
        case .appleFM:
            return "Apple Foundation Models is an OS service; there is no artifact to export."
        case .coreAI_qwen3_0_6b_base:
            return "Run `tools/export_model.sh base` (uv run coreai.llm.export Qwen/Qwen3-0.6B --platform iOS) and copy the bundle into \(searchDirectories.map(\.path).joined(separator: " or ")), named \(id.rawValue).aimodel."
        case .coreAI_qwen3_0_6b_reasoning:
            return "Run `tools/export_model.sh reasoning` (uv run coreai.llm.export Qwen/Qwen3-0.6B --platform iOS, reasoning-variant tokenizer) and copy the bundle into \(searchDirectories.map(\.path).joined(separator: " or ")), named \(id.rawValue).aimodel."
        case .coreAI_qwen3_0_6b_rlvr:
            return "Train on the Mac with the book's ch. 6 code, then run `tools/export_checkpoint.py` (state_dict → HF → coreai.llm.export) and copy the bundle into \(searchDirectories.map(\.path).joined(separator: " or ")), named \(id.rawValue).aimodel."
        case .coreAI_qwen3_0_6b_distilled:
            return "Run the ch. 8 Mac SFT, then `tools/export_checkpoint.py` (state_dict → HF → coreai.llm.export, reasoning tokenizer) and copy the bundle into \(searchDirectories.map(\.path).joined(separator: " or ")), named \(id.rawValue).aimodel."
        }
    }

    /// Directories searched for artifacts, in order: the env override (if
    /// set), then Application Support/ReasoningKit/Models.
    public static var searchDirectories: [URL] {
        var dirs: [URL] = []
        if let override = ProcessInfo.processInfo.environment[directoryOverrideVariable] {
            dirs.append(URL(fileURLWithPath: override, isDirectory: true))
        }
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            dirs.append(appSupport.appendingPathComponent("ReasoningKit/Models", isDirectory: true))
        }
        return dirs
    }

    /// Location of the artifact for `id`, or `.artifactMissing` with the
    /// export command in the message.
    public static func url(for id: BackendID) throws -> URL {
        for dir in searchDirectories {
            for ext in artifactExtensions {
                let candidate = dir.appendingPathComponent("\(id.rawValue).\(ext)")
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        throw ReasoningKitError.artifactMissing(id, hint: exportHint(for: id))
    }

    public static func isArtifactAvailable(_ id: BackendID) -> Bool {
        (try? url(for: id)) != nil
    }
}
