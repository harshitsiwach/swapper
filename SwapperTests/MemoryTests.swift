import XCTest
@testable import Swapper

final class MemoryTests: XCTestCase {
    func testExplicitLocalOptInOnlyAndIndependentErasure() throws {
        let name = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        store.set("other", forKey: BoardLibrary.key)
        SwappyMemory.record(.gas, in: store)
        XCTAssertNil(store.object(forKey: SwappyMemory.key))
        var memory = SwappyMemory()
        memory.favorites = ["solana.sol", "bitcoin.btc"]
        XCTAssertTrue(SwappyMemory.save(memory, in: store))
        for _ in 0..<2 { SwappyMemory.record(.costs, in: store) }
        let restored = try XCTUnwrap(SwappyMemory.read(store))
        XCTAssertEqual(restored.learned, ["costs"])
        XCTAssertEqual(restored.next, .gas)
        XCTAssertEqual(restored.assets.map(\.ticker), ["SOL", "BTC"])
        memory.favorites = ["unknown"]
        XCTAssertFalse(SwappyMemory.save(memory, in: store))
        XCTAssertEqual(SwappyMemory.read(store), restored)
        XCTAssertTrue(SwappyMemory.save(nil, in: store))
        XCTAssertEqual(store.string(forKey: BoardLibrary.key), "other")
        XCTAssertNil(SwappyMemory.read(store))
    }

    func testMemoryCommandsOnlyOpenSettings() {
        for input in ["Memory", "Show my memory", "Forget my preferences"] {
            XCTAssertEqual(CoachRequest.parse(input)?.action, .memory)
            XCTAssertNil(CoachRequest.parse(input)?.prompt)
        }
    }
}
