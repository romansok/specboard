// Runs all the checks against throwaway data. Run: swift run CoreCheck
import Foundation

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("specboard-check-\(UUID().uuidString)")

try MainActor.assumeIsolated {
    defer { try? FileManager.default.removeItem(at: dir) }
    try checkStorage(in: dir)
    try checkImport(in: dir)
    try checkImportLimit(in: dir)
    try checkRules(in: dir)
    try checkStorageFailures(in: dir)
    checkModels()
    try checkAgents(in: dir)
    try checkReusableAgents(in: dir)
    try checkAgentCategories(in: dir)
    try checkUpgrade(in: dir)
    try checkComments(in: dir)
    try checkTaskLog(in: dir)
    try checkAgentRequests(in: dir)
    try checkLog(in: dir)
    try checkRequests(in: dir)
    checkRequestParser()
    try checkConnections(in: dir)
    try checkServerFailures(in: dir)
    try checkMCP(in: dir)
    checkMarkdown()
    checkDiagrams()
    try checkScreenState(in: dir)
    try checkDrafts(in: dir)
    checkDirections()
    checkEditor()
    try checkWindows(in: dir)
    print(failures == 0 ? "All checks passed" : "\(failures) failed")
}
if MainActor.assumeIsolated({ failures > 0 }) { exit(1) }
