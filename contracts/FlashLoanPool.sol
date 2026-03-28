// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

interface IFlashLoanReceiver {
    function executeOperation(
        address token,
        uint256 amount,
        uint256 fee,
        bytes calldata data
    ) external returns (bool);
}

/**
 * @title FlashLoanPool
 * @notice Aave-inspired flash loan lending pool with liquidity provider shares
 * @dev Providers deposit tokens and earn fees from flash loan usage
 */
contract FlashLoanPool is ReentrancyGuard, Ownable {
    using SafeERC20 for IERC20;

    uint256 public constant FEE_BPS = 9;   // 0.09% fee (same as Aave V3)
    uint256 public constant BPS = 10000;

    /// @notice token => provider => share amount
    mapping(address => mapping(address => uint256)) public providerShares;
    /// @notice token => total shares issued
    mapping(address => uint256) public totalShares;

    event LiquidityAdded(address indexed provider, address indexed token, uint256 amount, uint256 shares);
    event LiquidityRemoved(address indexed provider, address indexed token, uint256 amount, uint256 shares);
    event FlashLoanExecuted(address indexed receiver, address indexed token, uint256 amount, uint256 fee);

    constructor() Ownable(msg.sender) {}

    /**
     * @notice Deposit tokens and receive proportional shares
     * @param token ERC-20 token address
     * @param amount Amount to deposit
     */
    function addLiquidity(address token, uint256 amount) external nonReentrant {
        require(amount > 0, "Amount must be > 0");

        uint256 poolBalance = IERC20(token).balanceOf(address(this));
        uint256 shares;

        if (totalShares[token] == 0 || poolBalance == 0) {
            shares = amount;
        } else {
            shares = (amount * totalShares[token]) / poolBalance;
        }

        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        providerShares[token][msg.sender] += shares;
        totalShares[token] += shares;

        emit LiquidityAdded(msg.sender, token, amount, shares);
    }

    /**
     * @notice Burn shares and withdraw underlying tokens + accrued fees
     * @param token ERC-20 token address
     * @param shares Share amount to burn
     */
    function removeLiquidity(address token, uint256 shares) external nonReentrant {
        require(providerShares[token][msg.sender] >= shares, "Insufficient shares");
        require(totalShares[token] > 0, "No shares outstanding");

        uint256 poolBalance = IERC20(token).balanceOf(address(this));
        uint256 amount = (shares * poolBalance) / totalShares[token];

        providerShares[token][msg.sender] -= shares;
        totalShares[token] -= shares;

        IERC20(token).safeTransfer(msg.sender, amount);
        emit LiquidityRemoved(msg.sender, token, amount, shares);
    }

    /**
     * @notice Execute a flash loan
     * @param receiver Contract that implements IFlashLoanReceiver
     * @param token Token to borrow
     * @param amount Amount to borrow
     * @param data Arbitrary data passed to receiver
     */
    function flashLoan(
        address receiver,
        address token,
        uint256 amount,
        bytes calldata data
    ) external nonReentrant {
        require(amount > 0, "Amount must be > 0");
        require(receiver != address(0), "Invalid receiver");

        uint256 balanceBefore = IERC20(token).balanceOf(address(this));
        require(balanceBefore >= amount, "Insufficient pool liquidity");

        uint256 fee = (amount * FEE_BPS) / BPS;
        if (fee == 0) fee = 1; // minimum 1 wei

        IERC20(token).safeTransfer(receiver, amount);

        bool success = IFlashLoanReceiver(receiver).executeOperation(token, amount, fee, data);
        require(success, "Flash loan: receiver returned false");

        uint256 balanceAfter = IERC20(token).balanceOf(address(this));
        require(balanceAfter >= balanceBefore + fee, "Flash loan: repayment insufficient");

        emit FlashLoanExecuted(receiver, token, amount, fee);
    }

    /// @notice Get current pool balance for a token
    function getPoolBalance(address token) external view returns (uint256) {
        return IERC20(token).balanceOf(address(this));
    }

    /// @notice Get provider's current token balance including accrued fees
    function getProviderBalance(address token, address provider) external view returns (uint256) {
        if (totalShares[token] == 0) return 0;
        uint256 poolBalance = IERC20(token).balanceOf(address(this));
        return (providerShares[token][provider] * poolBalance) / totalShares[token];
    }
}
