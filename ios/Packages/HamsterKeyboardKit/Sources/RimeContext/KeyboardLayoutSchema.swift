enum KeyboardLayoutSchema {
  static func isNineGrid(_ schemaID: String) -> Bool {
    schemaID == "t9" || schemaID.hasSuffix("_t9") || schemaID.hasPrefix("t9_")
  }

  static func desiredSchema(
    for layout: KeyboardType,
    currentSchemaID: String?,
    deployedSchemaIDs: Set<String>,
    userSchemaID: String?
  ) -> String? {
    switch layout {
    case .chineseNineGrid:
      if let userSchemaID, isNineGrid(userSchemaID),
         userSchemaID == currentSchemaID || deployedSchemaIDs.contains(userSchemaID) {
        return userSchemaID
      }
      if let currentSchemaID, isNineGrid(currentSchemaID) { return currentSchemaID }
      return deployedSchemaIDs.contains("t9") ? "t9" : currentSchemaID
    case .chinese, .custom:
      return userSchemaID ?? currentSchemaID
    default:
      return currentSchemaID
    }
  }
}
