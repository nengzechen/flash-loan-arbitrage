// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

interface IFlashLoanPool {
    function flashLoan(address receiver, address token, uint256 amount, bytes calldata data) external;
}

interface IDEX {
    function swap(address tokenIn, address tokenOut, uint256 amountIn) external returns (uint256 amountOut);
    function getPrice(address tokenIn, address tokenOut) external view returns (uint256);
}

/**
 * @title ArbitrageExecutor
 * @notice Uses flash loans to execute zero-capital cross-DEX arbitrage
 * @dev Borrows from FlashLoanPool, swaps A→B on dexA, B→A on dexB, repays loan + fee, keeps profit
 */
contract ArbitrageExecutor is Ownable {
    using SafeERC20 for IERC20;

    IFlashLoanPool public immutable flashLoanPool;

    struct ArbitrageParams {
        address dexA;              // DEX where we buy intermediateToken cheap
        address dexB;              // DEX where we sell intermediateToken expensive
        address intermediateToken; // Token we swap through
        address profitRecipient;   // Where profit goes
    }

    event ArbitrageExecuted(
        address indexed baseToken,
        address indexed intermediateToken,
        uint256 loanAmount,
        uint256 fee,
        uint256 profit
    );

    constructor(address _flashLoanPool) Ownable(msg.sender) {
        require(_flashLoanPool != address(0), "Invalid pool address");
        flashLoanPool = IFlashLoanPool(_flashLoanPool);
    }

    /**
     * @notice Trigger flash loan arbitrage between two DEXes
     * @param baseToken Token to borrow and profit in
     * @param amount Flash loan amount
     * @param dexA DEX where baseToken is cheaper (buy intermediateToken here)
     * @param dexB DEX where intermediateToken is more expensive (sell here)
     * @param intermediateToken Middle token in the swap path
     */
    function executeArbitrage(
        address baseToken,
        uint256 amount,
        address dexA,
        address dexB,
        address intermediateToken
    ) external onlyOwner {
        ArbitrageParams memory params = ArbitrageParams({
            dexA: dexA,
            dexB: dexB,
            intermediateToken: intermediateToken,
            profitRecipient: msg.sender
        });
        flashLoanPool.flashLoan(address(this), baseToken, amount, abi.encode(params));
    }

    /**
     * @notice Flash loan callback — executes the arbitrage logic
     * @dev Called by FlashLoanPool during flashLoan(); must repay amount + fee
     */
    function executeOperation(
        address baseToken,
        uint256 amount,
        uint256 fee,
        bytes calldata data
    ) external returns (bool) {
        require(msg.sender == address(flashLoanPool), "Caller not flash loan pool");

        ArbitrageParams memory params = abi.decode(data, (ArbitrageParams));

        // Step 1: baseToken → intermediateToken on dexA (buy cheap)
        IERC20(baseToken).approve(params.dexA, amount);
        uint256 intermediateAmount = IDEX(params.dexA).swap(baseToken, params.intermediateToken, amount);
        require(intermediateAmount > 0, "DexA swap returned 0");

        // Step 2: intermediateToken → baseToken on dexB (sell expensive)
        IERC20(params.intermediateToken).approve(params.dexB, intermediateAmount);
        uint256 returnAmount = IDEX(params.dexB).swap(params.intermediateToken, baseToken, intermediateAmount);

        uint256 repayAmount = amount + fee;
        require(returnAmount >= repayAmount, "Arbitrage unprofitable after fees");

        uint256 profit = returnAmount - repayAmount;

        // Repay flash loan (pool pulls from this contract)
        IERC20(baseToken).safeTransfer(msg.sender, repayAmount);

        // Send profit to recipient
        if (profit > 0) {
            IERC20(baseToken).safeTransfer(params.profitRecipient, profit);
        }

        emit ArbitrageExecuted(baseToken, params.intermediateToken, amount, fee, profit);
        return true;
    }

    /**
     * @notice Simulate arbitrage profitability off-chain before executing
     * @return expectedProfit Expected profit after repaying flash loan + fee
     * @return profitable Whether the trade is profitable
     */
    function simulateArbitrage(
        address baseToken,
        uint256 amount,
        address dexA,
        address dexB,
        address intermediateToken,
        uint256 feeBps
    ) external view returns (uint256 expectedProfit, bool profitable) {
        uint256 priceAtoB = IDEX(dexA).getPrice(baseToken, intermediateToken);
        uint256 priceBtoA = IDEX(dexB).getPrice(intermediateToken, baseToken);

        if (priceAtoB == 0 || priceBtoA == 0) return (0, false);

        uint256 intermediateAmount = (amount * priceAtoB) / 1e18;
        uint256 returnAmount = (intermediateAmount * priceBtoA) / 1e18;

        uint256 fee = (amount * feeBps) / 10000;
        if (fee == 0) fee = 1;
        uint256 repayAmount = amount + fee;

        if (returnAmount > repayAmount) {
            expectedProfit = returnAmount - repayAmount;
            profitable = true;
        }
    }

    /// @notice Emergency: withdraw any stuck tokens
    function rescueTokens(address token) external onlyOwner {
        uint256 balance = IERC20(token).balanceOf(address(this));
        if (balance > 0) IERC20(token).safeTransfer(owner(), balance);
    }
}
