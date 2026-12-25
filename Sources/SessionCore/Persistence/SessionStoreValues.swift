import Foundation

extension SessionStore {
    struct Values {
        var rootDirectory: URL?
        var policyVerificationHook: ((URL) throws -> Void)?
        var importSourceOpenedHook: (() throws -> Void)?
        var persistenceFaultHook: ((PersistenceFaultPoint) throws -> Void)?
        var importedMediaIDFactory: (() -> UUID)?
        var fileAttributeHook: ((URL) throws -> Void)?
        var sessionDecodeHook: ((URL) -> Void)?
        var importedMediaByteLimit = SessionStore.maximumImportedMediaBytes
        var journalByteLimit = SessionStore.maximumObservationJournalBytes
        var importCapacityOverride: Int64?
    }

    convenience init(_ values: Values) {
        self.init(rootDirectory: values.rootDirectory)
        policyVerificationHook = values.policyVerificationHook
        importSourceOpenedHook = values.importSourceOpenedHook
        persistenceFaultHook = values.persistenceFaultHook
        fileAttributeHook = values.fileAttributeHook
        sessionDecodeHook = values.sessionDecodeHook
        importedMediaByteLimit = values.importedMediaByteLimit
        journalByteLimit = values.journalByteLimit
        importCapacityOverride = values.importCapacityOverride
        if let importedMediaIDFactory = values.importedMediaIDFactory {
            self.importedMediaIDFactory = importedMediaIDFactory
        }
    }
}
