// Supply sandbox client settings at build time. Never include a partner key.
const appId = int.fromEnvironment('TAPPAY_APP_ID');
const appKey = String.fromEnvironment('TAPPAY_APP_KEY');
const merchantName = String.fromEnvironment('TAPPAY_MERCHANT_NAME');
const appleMerchantId = String.fromEnvironment('APPLE_MERCHANT_ID');
const walletAmount = int.fromEnvironment('WALLET_AMOUNT_TWD');
const googleMerchantId = String.fromEnvironment('GOOGLE_MERCHANT_ID');
