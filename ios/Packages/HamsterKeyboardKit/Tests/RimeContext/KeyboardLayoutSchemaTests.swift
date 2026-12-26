import XCTest

@testable import HamsterKeyboardKit

final class KeyboardLayoutSchemaTests: XCTestCase {
  private let deployed: Set<String> = ["wanxiang", "t9", "custom_t9", "t9_custom"]

  func testSwitchFromChinese26ToNineGrid() {
    XCTAssertEqual(KeyboardLayoutSchema.desiredSchema(
      for: .chineseNineGrid, currentSchemaID: "wanxiang", deployedSchemaIDs: deployed, userSchemaID: "wanxiang"
    ), "t9")
  }

  func testRestoreUserSchemaOnChinese26OrCustomLayout() {
    let layouts: [KeyboardType] = [.chinese(.lowercased), .custom(named: "my-layout", case: .lowercased)]
    for layout in layouts {
      XCTAssertEqual(KeyboardLayoutSchema.desiredSchema(
        for: layout, currentSchemaID: "t9", deployedSchemaIDs: deployed, userSchemaID: "wanxiang"
      ), "wanxiang")
    }
  }

  func testTemporaryLayoutsKeepTheActiveSchema() {
    let layouts: [KeyboardType] = [.numeric, .numericNineGrid, .chineseNumeric, .symbolic, .chineseSymbolic, .alphabetic(.lowercased)]
    for layout in layouts {
      XCTAssertEqual(KeyboardLayoutSchema.desiredSchema(
        for: layout, currentSchemaID: "t9", deployedSchemaIDs: deployed, userSchemaID: "wanxiang"
      ), "t9")
      XCTAssertEqual(KeyboardLayoutSchema.desiredSchema(
        for: layout, currentSchemaID: "wanxiang", deployedSchemaIDs: deployed, userSchemaID: "wanxiang"
      ), "wanxiang")
    }
  }

  func testKeepManuallySelectedNineGridSchema() {
    for schemaID in ["t9", "custom_t9", "t9_custom"] {
      XCTAssertEqual(KeyboardLayoutSchema.desiredSchema(
        for: .chineseNineGrid, currentSchemaID: schemaID, deployedSchemaIDs: deployed, userSchemaID: schemaID
      ), schemaID)
    }
    XCTAssertEqual(KeyboardLayoutSchema.desiredSchema(
      for: .chineseNineGrid, currentSchemaID: "t9", deployedSchemaIDs: deployed, userSchemaID: "custom_t9"
    ), "custom_t9")
  }

  func testMissingT9KeepsCurrentSchema() {
    XCTAssertEqual(KeyboardLayoutSchema.desiredSchema(
      for: .chineseNineGrid, currentSchemaID: "wanxiang", deployedSchemaIDs: ["wanxiang"], userSchemaID: "wanxiang"
    ), "wanxiang")
  }

  func testDefaultLayoutIsNineGrid() {
    XCTAssertEqual(KeyboardLayoutSchema.desiredSchema(
      for: .chineseNineGrid, currentSchemaID: nil, deployedSchemaIDs: deployed, userSchemaID: "wanxiang"
    ), "t9")
  }
}
