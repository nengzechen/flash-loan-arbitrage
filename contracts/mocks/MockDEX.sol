// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title MockDEX
 * @notice Simplified DEX for testing — uses fixed exchange rates
 * @dev price[tokenIn][tokenOut] = how many tokenOut per 1 tokenIn (scaled 1e18)
 */
contract MockDEX is Ownable {
    using SafeERC20 for IERC20;

    mapping(address => mapping(address => uint256)) public prices;

    constructor() Ownable(msg.sender) {}

    function setPrice(address tokenIn, address tokenOut, uint256 price) external onlyOwner {
        prices[tokenIn][tokenOut] = price;
    }

    /// @notice Seed liquidity into this DEX
    function seed(address token, uint256 amount) external {
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
    }

    function swap(
        address tokenIn,
        address tokenOut,
        uint256 amountIn
    ) external returns (uint256 amountOut) {
        uint256 price = prices[tokenIn][tokenOut];
        require(price > 0, "MockDEX: price not set");

        amountOut = (amountIn * price) / 1e18;
        require(amountOut > 0, "MockDEX: insufficient output amount");
        require(
            IERC20(tokenOut).balanceOf(address(this)) >= amountOut,
            "MockDEX: insufficient liquidity"
        );

        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        IERC20(tokenOut).safeTransfer(msg.sender, amountOut);
    }

    function getPrice(address tokenIn, address tokenOut) external view returns (uint256) {
        return prices[tokenIn][tokenOut];
    }
}
