import { Buffer } from 'buffer';
import {
  Connection, PublicKey, SystemProgram, Transaction, VersionedTransaction,
} from '@solana/web3.js';
import {
  TOKEN_PROGRAM_ID, TOKEN_2022_PROGRAM_ID, createAssociatedTokenAccountIdempotentInstruction, createTransferCheckedInstruction,
  getAssociatedTokenAddress, unpackAccount, unpackMint,
} from '@solana/spl-token';
import { base58 } from '@scure/base';
import { getSolanaProvider } from './solana-provider.js';
import { isSolanaWalletAddress } from '../addresses.js';
import { depositModeFor, isNativeAsset } from '../assets.js';
import { baseUnitsToDecimalString, decimalToBaseUnits } from '../amount.js';

const MAINNET = '5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d';
const RPC_URL = import.meta.env?.VITE_SOLANA_RPC_URL || 'https://api.mainnet-beta.solana.com';
export const solanaConnection = new Connection(RPC_URL, { commitment: 'confirmed', disableRetryOnRateLimit: true });

export async function signatureStatus(signature, signal) {
  if (await solanaConnection.getGenesisHash() !== MAINNET) throw new Error('Cannot verify Solana mainnet.');
  signal?.throwIfAborted();
  const { value } = await solanaConnection.getSignatureStatuses([signature], { searchTransactionHistory: true });
  const status = value[0];
  if (value.length === 1) {
    if (status === null || status?.confirmationStatus === 'processed') return 'pending';
    if (['confirmed', 'finalized'].includes(status?.confirmationStatus) && Number.isSafeInteger(status.slot) && status.slot >= 0) {
      if (status.err === null) return 'confirmed';
      if (status.err) return 'failed';
    }
  }
  throw new Error('Cannot verify signature status.');
}

export async function priorityFee() {
  if (await solanaConnection.getGenesisHash() !== MAINNET) throw new Error('Cannot verify Solana mainnet.');
  const rows = await solanaConnection.getRecentPrioritizationFees();
  const samples = rows.map(row => lamports(row.prioritizationFee));
  if (!samples.length) throw new Error('No priority fee samples.');
  samples.sort((a, b) => a === b ? 0 : a < b ? -1 : 1);
  return samples[Math.floor(samples.length / 2)];
}

async function verifiedMint(asset) {
  const mint = new PublicKey(asset.address);
  const account = await solanaConnection.getAccountInfo(mint);
  const program = account?.owner;
  if (!program?.equals(TOKEN_PROGRAM_ID) && !program?.equals(TOKEN_2022_PROGRAM_ID)) {
    throw new Error('Cannot verify the SPL mint program.');
  }
  const info = unpackMint(mint, account, program);
  if (!info.isInitialized || info.decimals > 77 || (asset.decimals != null && asset.decimals !== info.decimals)) {
    throw new Error('The token decimals do not match the mint.');
  }
  return { mint, program, decimals: info.decimals };
}

function lamports(value) {
  if (!Number.isSafeInteger(value) || value < 0) throw new Error('Cannot verify the SOL amount.');
  return BigInt(value);
}

/** Formatted balance string for a Solana asset. */
export async function fetchSolanaBalance(address, asset) {
  if (depositModeFor(asset) !== 'solana' || await solanaConnection.getGenesisHash() !== MAINNET) {
    throw new Error('Cannot verify the Solana mainnet balance.');
  }
  const owner = new PublicKey(address);
  if (isNativeAsset(asset)) {
    return baseUnitsToDecimalString(lamports(await solanaConnection.getBalance(owner)), 9);
  }
  const token = await verifiedMint(asset);
  const ata = await getAssociatedTokenAddress(token.mint, owner, false, token.program);
  const account = await solanaConnection.getAccountInfo(ata);
  return account ? baseUnitsToDecimalString(verifyAccount(ata, account, token, owner), token.decimals) : '0';
}

function verifyAccount(address, info, { mint, program }, owner) {
  const token = unpackAccount(address, info, program);
  if (!token.isInitialized || token.isFrozen || !token.owner.equals(owner) || !token.mint.equals(mint)) {
    throw new Error('Cannot verify the associated token account.');
  }
  return token.amount;
}

function simulatedAccount(row) {
  if (!row || row.data?.[1] !== 'base64') throw new Error('Missing simulated token account.');
  return { owner: new PublicKey(row.owner), data: Buffer.from(row.data[0], 'base64') };
}

export async function prepareSolanaDeposit({ asset, account, depositAddress, amountIn, refreshOrder, expectedProvider, privy }) {
  const provider = privy ? expectedProvider : getSolanaProvider();
  const checkWallet = () => {
    if (privy) return privy.check(account, expectedProvider);
    if (!provider || (expectedProvider && provider !== expectedProvider) ||
        provider !== getSolanaProvider() || provider.publicKey?.toBase58() !== account) {
      throw new Error('Check your Solana wallet account before continuing.');
    }
  };
  checkWallet();
  const fromPubkey = new PublicKey(account);
  const toPubkey = new PublicKey(depositAddress);
  if (depositModeFor(asset) !== 'solana' || account === depositAddress || !isSolanaWalletAddress(account) ||
      !isSolanaWalletAddress(depositAddress) || !PublicKey.isOnCurve(fromPubkey) ||
      await solanaConnection.getGenesisHash() !== MAINNET) throw new Error('Check the Solana mainnet network and deposit address.');
  const token = isNativeAsset(asset) ? null : await verifiedMint(asset);
  const decimals = token ? token.decimals : 9;
  const baseAmount = decimalToBaseUnits(amountIn, decimals);
  if (baseAmount <= 0n || baseAmount >= 1n << 64n) throw new Error('Check the transfer amount.');

  const tx = new Transaction();
  const addresses = [account];
  let verifyTokens;
  if (!token) {
    tx.add(SystemProgram.transfer({ fromPubkey, toPubkey, lamports: baseAmount }));
  } else {
    const { mint, program } = token;
    const source = await getAssociatedTokenAddress(mint, fromPubkey, false, program);
    const destination = await getAssociatedTokenAddress(mint, toPubkey, false, program);
    addresses.push(source.toBase58(), destination.toBase58());
    const [fromInfo, toInfo] = await solanaConnection.getMultipleAccountsInfo([source, destination]);
    const available = fromInfo ? verifyAccount(source, fromInfo, token, fromPubkey) : 0n;
    const previous = toInfo ? verifyAccount(destination, toInfo, token, toPubkey) : 0n;
    if (available < baseAmount) {
      throw new Error(`Not enough ${asset.ticker} in the sending wallet's associated account.`);
    }
    if (!toInfo) {
      tx.add(createAssociatedTokenAccountIdempotentInstruction(fromPubkey, destination, toPubkey, mint, program));
    }
    tx.add(createTransferCheckedInstruction(source, mint, destination, fromPubkey, baseAmount, decimals, [], program));
    verifyTokens = async ([, from, to]) => {
      const post = simulatedAccount(to);
      if (available - verifyAccount(source, simulatedAccount(from), token, fromPubkey) !== baseAmount ||
          verifyAccount(destination, post, token, toPubkey) - previous !== baseAmount) {
        throw new Error('The simulated token transfer does not match the deposit.');
      }
      if (toInfo) return 0n;
      // Token-2022 accounts can be larger than classic SPL accounts.
      const rent = lamports(await solanaConnection.getMinimumBalanceForRentExemption(post.data.length));
      if (!rent || rent !== lamports(to.lamports)) throw new Error('Cannot verify the token account rent.');
      return rent;
    };
  }

  tx.feePayer = fromPubkey;
  tx.recentBlockhash = (await solanaConnection.getLatestBlockhash()).blockhash;
  const message = tx.compileMessage();
  const bytes = message.serialize();
  const [balance, estimate, simulation] = await Promise.all([
    solanaConnection.getBalance(fromPubkey), solanaConnection.getFeeForMessage(message),
    solanaConnection.simulateTransaction(new VersionedTransaction(message), {
      commitment: 'confirmed', sigVerify: false, accounts: { encoding: 'base64', addresses },
    }),
  ]);
  const fee = lamports(estimate.value);
  const { accounts, err } = simulation.value;
  if (!fee || err !== null || accounts?.length !== addresses.length || accounts[0]?.owner !== SystemProgram.programId.toBase58()) {
    throw new Error('Cannot verify the simulated accounts. Check your sending wallet.');
  }
  const rent = verifyTokens ? await verifyTokens(accounts) : 0n;
  const debit = fee + rent + (token ? 0n : baseAmount);
  if (lamports(balance) - lamports(accounts[0].lamports) !== debit) {
    throw new Error('Cannot verify the simulated transfer and fees. Check your SOL balance.');
  }
  return {
    fee: `${baseUnitsToDecimalString(fee, 9)} SOL`,
    rent: rent ? `${baseUnitsToDecimalString(rent, 9)} SOL` : null,
    submit: async (askWallet, beforeBroadcast) => {
      checkWallet();
      const signed = await askWallet(() => privy ?
        privy.sign(tx.serialize({ requireAllSignatures: false, verifySignatures: false })) :
        provider.signTransaction(tx));
      const signedTx = Transaction.from(privy ? signed : signed.serialize());
      if (!bytes.equals(signedTx.serializeMessage()) || !signedTx.verifySignatures()) {
        throw new Error('The wallet returned a different or unsigned transfer.');
      }
      // A wallet switch can pause polling. Recheck the unpaid order after
      // signing, then check the account and marker immediately before sending.
      await refreshOrder?.();
      checkWallet();
      beforeBroadcast();
      const hash = await solanaConnection.sendRawTransaction(signedTx.serialize(), { skipPreflight: false, maxRetries: 0 });
      if (hash !== base58.encode(signedTx.signature)) throw new Error('Cannot verify the submitted signature.');
      return hash;
    },
  };
}
