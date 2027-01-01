// Read-only Hyperliquid responses for the Node and Privy browser tests.
// The leading unavailable contracts deliberately move BTC to testnet ID 3.
export function perpsFixture(user) {
  const state = {
    user, role: 'user', mode: 'disabled', mark: '50000', leverage: { type: 'isolated', value: 1 },
    positions: [], orders: [], fills: [], funding: [], status: { status: 'unknownOid' },
    capacity: ['1', '1'], available: ['1000', '1000'], timeOffset: 0, reads: [],
  };
  function read(query) {
    const time = Date.now();
    const { mark, leverage, reads } = state;
    reads.push(query);
    const btc = { name: 'BTC', szDecimals: 5, maxLeverage: 40, marginTableId: 40 };
    const old = { ...btc, name: 'DELISTED', isDelisted: true };
    const context = { midPx: mark, markPx: mark, oraclePx: mark, prevDayPx: '49000', openInterest: '5',
      dayNtlVlm: '300000', funding: '0.00001' };
    switch (query.type) {
      case 'perpCategories': return [];
      case 'metaAndAssetCtxs': return [{ universe: [old, old, old, btc], collateralToken: 0 }, [null, null, null, context]];
      case 'l2Book': return { coin: 'BTC', time, levels: [[{ px: '49999', sz: '2' }], [{ px: '50001', sz: '1' }]] };
      case 'candleSnapshot': return [1, 0].map(n => ({ s: 'BTC', i: '15m', t: time - n * 900000,
        l: '49000', h: '50100', o: '49200', c: '50000', v: '10' }));
      case 'userRole': return { role: state.role };
      case 'userAbstraction': return state.mode;
      case 'clearinghouseState': return {
        time: time + state.timeOffset, marginSummary: { accountValue: '1000' },
        assetPositions: state.positions.map(position => ({ type: 'oneWay', position })),
      };
      case 'activeAssetData': return { user: state.user, coin: 'BTC', markPx: mark, leverage,
        availableToTrade: state.available, maxTradeSzs: state.capacity };
      case 'openOrders': return state.orders;
      case 'userFees': return { userCrossRate: '0.00045' };
      case 'userFillsByTime': return state.fills;
      case 'userFunding': return state.funding;
      case 'orderStatus': return state.status;
      default: throw new Error(`Unexpected market request: ${query.type}`);
    }
  }
  return { state, read };
}
