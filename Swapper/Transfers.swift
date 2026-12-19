import BigInt
import CryptoKit
import Foundation
import SolanaSwift

enum WalletError: LocalizedError, Equatable {
    case unavailable, invalid, rejected, stopped, timeout, uncertain, rpc, insufficient, network, browser, relay
    case gas(String), simulation, staleReview, bitcoinFunds, storage
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Wallet not found. Install it on this iPhone or use a manual deposit."
        case .invalid: return "Could not verify these transfer details. Refresh the order and check the wallet."
        case .rejected: return "Wallet declined the request."
        case .timeout: return "Wallet timed out. Check your wallet activity before trying again."
        case .stopped: return "Stopped waiting. Check your wallet for any pending requests."
        case .uncertain: return "No confirmation yet. Check the wallet and order before sending anything else."
        case .rpc: return "Network unavailable. Refresh or try again in a moment."
        case .insufficient: return "Not enough balance. Leave some of the network's gas coin for fees."
        case .network: return "Connect an account that supports this network, or use a manual deposit."
        case .browser: return "Couldn't open Reown Wallet. Check your default browser or connect another wallet."
        case .relay: return "Couldn't reach WalletConnect. Check your connection and try again, or choose another wallet."
        case .gas(let symbol): return "Not enough \(symbol) for this deposit and network costs. Add \(symbol) on the sending network first."
        case .bitcoinFunds: return "Not enough confirmed BTC at this address for the deposit and estimated fee. If funds are on other addresses, check your wallet and send manually."
        case .simulation: return "The deposit simulation failed. Check the token, balance and network fees before continuing."
        case .storage: return "Couldn't save payment progress. Don't send funds. Check your storage, wallet and order status."
        case .staleReview: return "The fee estimate expired. Review the deposit again before continuing."
        }
    }
}

struct DepositReview {
    enum Transfer {
        case evm(EVMTransfer)
        case solana(SolanaTransfer)
        case bitcoin(BitcoinTransfer)
    }

    let id = UUID()
    let order: LocalOrder
    let sender: String
    let transfer: Transfer
    let cost: NetworkCost
    let checkedAt: Date

    func validate(current: LocalOrder, account: String?, now: Date = Date()) throws {
        guard current == order, current.acceptsDeposit(at: now), account == sender else { throw WalletError.invalid }
        guard (0...45).contains(now.timeIntervalSince(checkedAt)) else { throw WalletError.staleReview }
        switch transfer {
        case .evm(let tx):
            guard tx.matches(order, sender: sender) else { throw WalletError.invalid }
        case .solana(let tx):
            guard tx.assetID == order.fromId, tx.recipient == order.depositAddress, Base58.encode(tx.signer) == sender,
                  tx.units == UInt64(try Amounts.baseUnitsString(order.amountIn, decimals: tx.decimals)) else {
                throw WalletError.invalid
            }
        case .bitcoin(let tx):
            guard tx == (try BitcoinTransfer(order: order, account: sender)) else { throw WalletError.invalid }
        }
    }
}

struct EVMNetwork {
    let id: Int
    let rpc: String
    let explorer: String

    // Matches viem/chains in the web app.
    static let all: [String: EVMNetwork] = [
        "ethereum": .init(id: 1, rpc: "ethereum.reth.rs/rpc", explorer: "etherscan.io"),
        "base": .init(id: 8453, rpc: "mainnet.base.org", explorer: "basescan.org"),
        "arbitrum": .init(id: 42161, rpc: "arb1.arbitrum.io/rpc", explorer: "arbiscan.io"),
        "polygon": .init(id: 137, rpc: "polygon.drpc.org", explorer: "polygonscan.com"),
        "bsc": .init(id: 56, rpc: "56.rpc.thirdweb.com", explorer: "bscscan.com"),
        "ink": .init(id: 57073, rpc: "rpc-gel.inkonchain.com", explorer: "explorer.inkonchain.com"),
        "mantle": .init(id: 5000, rpc: "rpc.mantle.xyz", explorer: "mantlescan.xyz"),
        "gnosis": .init(id: 100, rpc: "rpc.gnosischain.com", explorer: "gnosisscan.io"),
        "fraxtal": .init(id: 252, rpc: "rpc.frax.com", explorer: "fraxscan.com"),
        "plasma": .init(id: 9745, rpc: "rpc.plasma.to", explorer: "plasmascan.to"),
        "robinhood": .init(id: 4663, rpc: "rpc.mainnet.chain.robinhood.com", explorer: "robinhoodchain.blockscout.com")
    ]
}

struct EVMTransfer {
    let network: EVMNetwork
    let from: String
    let to: String
    let value: BigUInt
    let data: String
    let decimals: Int

    init(asset: Asset, sender: String, recipient: String, amount: String, decimals: Int) throws {
        guard asset.walletSupported, let network = EVMNetwork.all[asset.chain],
              AddressValidator.isEVMAddress(sender),
              AddressValidator.isValid(chainId: asset.chain, address: recipient),
              sender.lowercased() != recipient.lowercased(),
              asset.decimals == nil || asset.decimals == decimals,
              let units = BigUInt(try Amounts.baseUnitsString(amount, decimals: decimals)),
              units.bitWidth <= 256 else { throw WalletError.invalid }
        self.network = network
        self.decimals = decimals
        from = sender
        if asset.isNative {
            to = recipient
            value = units
            data = "0x"
        } else {
            guard let contract = asset.address?.lowercased(), AddressValidator.isEVMAddress(contract)
            else { throw WalletError.invalid }
            to = contract
            value = 0
            let hex = String(units, radix: 16)
            // transfer(address,uint256) only. No allowances or arbitrary contract calls.
            data = "0xa9059cbb" + String(repeating: "0", count: 24) + recipient.dropFirst(2).lowercased()
                + String(repeating: "0", count: 64 - hex.count) + hex
        }
    }

    var payload: [String: String] {
        ["from": from, "to": to, "value": "0x" + String(value, radix: 16),
         "data": data, "chainId": "0x" + String(network.id, radix: 16)]
    }

    func matches(_ order: LocalOrder, sender: String) -> Bool {
        guard let asset = AssetRegistry.asset(id: order.fromId),
              let exact = try? EVMTransfer(asset: asset, sender: sender, recipient: order.depositAddress,
                                           amount: order.amountIn, decimals: decimals) else { return false }
        return exact.payload == payload
    }
}

struct SolanaTransfer {
    let unsigned: Data
    let signer: Data
    let assetID: String
    let decimals: Int
    let recipient: String
    let sourceATA: String?
    let destinationATA: String?
    let units: UInt64

    init(asset: Asset, sender: String, recipient: String, amount: String,
         decimals: Int, program: PublicKey?, blockhash: String) throws {
        guard asset.walletSupported, asset.chain == "solana",
              AddressValidator.isSolanaWallet(sender), AddressValidator.isSolanaWallet(recipient),
              sender != recipient, Base58.decode(blockhash).count == 32,
              asset.decimals == nil || asset.decimals == decimals,
              let units = UInt64(try Amounts.baseUnitsString(amount, decimals: decimals)) else {
            throw WalletError.invalid
        }
        let payer = try PublicKey(string: sender)
        let wallet = try PublicKey(string: recipient)
        self.assetID = asset.id
        self.decimals = decimals
        self.recipient = recipient
        self.units = units
        let instructions: [TransactionInstruction]
        if asset.isNative {
            sourceATA = nil
            destinationATA = nil
            instructions = [SystemProgram.transferInstruction(from: payer, to: wallet, lamports: units)]
        } else {
            guard let program, program == TokenProgram.id || program == Token2022Program.id,
                  let address = asset.address else { throw WalletError.invalid }
            let mint = try PublicKey(string: address)
            let source = try PublicKey.associatedTokenAddress(walletAddress: payer, tokenMintAddress: mint, tokenProgramId: program)
            let target = try PublicKey.associatedTokenAddress(walletAddress: wallet, tokenMintAddress: mint, tokenProgramId: program)
            sourceATA = source.base58EncodedString
            destinationATA = target.base58EncodedString
            // CreateIdempotent + TransferChecked in one atomic wallet approval.
            let create = try AssociatedTokenProgram.createAssociatedTokenAccountInstruction(
                mint: mint, owner: wallet, payer: payer, tokenProgramId: program)
            let ensureATA = TransactionInstruction(keys: Array(create.keys.prefix(6)),
                                                    programId: create.programId, data: [UInt8(1)])
            let tokenType: SolanaTokenProgram.Type = program == TokenProgram.id ? TokenProgram.self : Token2022Program.self
            let transfer = tokenType.transferCheckedInstruction(
                source: source, mint: mint, destination: target, owner: payer, multiSigners: [],
                amount: units, decimals: UInt8(decimals))
            instructions = [ensureATA, transfer]
        }
        var transaction = Transaction(instructions: instructions, recentBlockhash: blockhash, feePayer: payer)
        unsigned = try transaction.serialize(requiredAllSignatures: false)
        signer = payer.data
    }

    func verify(_ signed: Data) throws -> String {
        // Single payer, one 64-byte Ed25519 signature followed by the exact reviewed message.
        guard signed.count == unsigned.count, signed.count > 65, signed.first == 1,
              signed.dropFirst(65) == unsigned.dropFirst(65) else { throw WalletError.invalid }
        let signature = signed.subdata(in: 1..<65)
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: signer)
        guard key.isValidSignature(signature, for: signed.dropFirst(65)) else { throw WalletError.invalid }
        return Base58.encode(signature)
    }
}
