const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("Flash Loan Arbitrage System", function () {
  let owner, alice, bob;
  let tokenA, tokenB;
  let pool;
  let executor;
  let dexA, dexB;

  const SUPPLY = ethers.parseEther("10000000");
  const POOL_DEPOSIT = ethers.parseEther("500000");
  const DEX_SEED = ethers.parseEther("2000000");
  const LOAN_AMOUNT = ethers.parseEther("100000");

  beforeEach(async () => {
    [owner, alice, bob] = await ethers.getSigners();

    const MockToken = await ethers.getContractFactory("MockToken");
    tokenA = await MockToken.deploy("Token A", "TKA", 18, SUPPLY);
    tokenB = await MockToken.deploy("Token B", "TKB", 18, SUPPLY);

    const MockDEX = await ethers.getContractFactory("MockDEX");
    dexA = await MockDEX.deploy();
    dexB = await MockDEX.deploy();

    const FlashLoanPool = await ethers.getContractFactory("FlashLoanPool");
    pool = await FlashLoanPool.deploy();

    const ArbitrageExecutor = await ethers.getContractFactory("ArbitrageExecutor");
    executor = await ArbitrageExecutor.deploy(await pool.getAddress());

    // Add liquidity to pool
    await tokenA.approve(await pool.getAddress(), POOL_DEPOSIT);
    await pool.addLiquidity(await tokenA.getAddress(), POOL_DEPOSIT);

    // dexA: 1 TKA = 1.1 TKB  (buy TKB here)
    await dexA.setPrice(await tokenA.getAddress(), await tokenB.getAddress(), ethers.parseEther("1.1"));
    // dexB: 1 TKB = 1.15 TKA  (sell TKB here — profitable spread!)
    await dexB.setPrice(await tokenB.getAddress(), await tokenA.getAddress(), ethers.parseEther("1.15"));

    // Seed DEX liquidity
    await tokenB.approve(await dexA.getAddress(), DEX_SEED);
    await dexA.seed(await tokenB.getAddress(), DEX_SEED);

    await tokenA.approve(await dexB.getAddress(), DEX_SEED);
    await dexB.seed(await tokenA.getAddress(), DEX_SEED);
  });

  describe("FlashLoanPool — Liquidity Management", () => {
    it("records pool balance after deposit", async () => {
      expect(await pool.getPoolBalance(await tokenA.getAddress())).to.equal(POOL_DEPOSIT);
    });

    it("provider balance equals deposit initially", async () => {
      const bal = await pool.getProviderBalance(await tokenA.getAddress(), owner.address);
      expect(bal).to.equal(POOL_DEPOSIT);
    });

    it("allows removing liquidity", async () => {
      const shares = await pool.providerShares(await tokenA.getAddress(), owner.address);
      await pool.removeLiquidity(await tokenA.getAddress(), shares / 2n);
      const remaining = await pool.getPoolBalance(await tokenA.getAddress());
      expect(remaining).to.be.lt(POOL_DEPOSIT);
    });

    it("reverts if removing more shares than owned", async () => {
      const tooMany = ethers.parseEther("999999999");
      await expect(
        pool.removeLiquidity(await tokenA.getAddress(), tooMany)
      ).to.be.revertedWith("Insufficient shares");
    });

    it("multiple providers share pool proportionally", async () => {
      await tokenA.transfer(alice.address, ethers.parseEther("100000"));
      await tokenA.connect(alice).approve(await pool.getAddress(), ethers.parseEther("100000"));
      await pool.connect(alice).addLiquidity(await tokenA.getAddress(), ethers.parseEther("100000"));

      const ownerBal = await pool.getProviderBalance(await tokenA.getAddress(), owner.address);
      const aliceBal = await pool.getProviderBalance(await tokenA.getAddress(), alice.address);
      // owner put in 500k, alice 100k → 5:1 ratio
      expect(ownerBal).to.be.closeTo(POOL_DEPOSIT, ethers.parseEther("1"));
      expect(aliceBal).to.be.closeTo(ethers.parseEther("100000"), ethers.parseEther("1"));
    });
  });

  describe("FlashLoanPool — Flash Loan Mechanics", () => {
    it("reverts if receiver does not repay", async () => {
      // owner.address doesn't implement executeOperation
      await expect(
        pool.flashLoan(owner.address, await tokenA.getAddress(), LOAN_AMOUNT, "0x")
      ).to.be.reverted;
    });

    it("reverts if amount exceeds pool balance", async () => {
      const tooMuch = ethers.parseEther("9999999999");
      await expect(
        pool.flashLoan(await executor.getAddress(), await tokenA.getAddress(), tooMuch, "0x")
      ).to.be.revertedWith("Insufficient pool liquidity");
    });
  });

  describe("ArbitrageExecutor — Profitable Arbitrage", () => {
    it("executes arbitrage and returns profit to owner", async () => {
      const beforeBalance = await tokenA.balanceOf(owner.address);

      await executor.executeArbitrage(
        await tokenA.getAddress(),
        LOAN_AMOUNT,
        await dexA.getAddress(),
        await dexB.getAddress(),
        await tokenB.getAddress()
      );

      const afterBalance = await tokenA.balanceOf(owner.address);
      const profit = afterBalance - beforeBalance;

      expect(profit).to.be.gt(0n);
      console.log(`    Profit: ${ethers.formatEther(profit)} TKA on ${ethers.formatEther(LOAN_AMOUNT)} TKA loan`);
    });

    it("pool earns flash loan fee on every loan", async () => {
      const poolBefore = await pool.getPoolBalance(await tokenA.getAddress());

      await executor.executeArbitrage(
        await tokenA.getAddress(),
        LOAN_AMOUNT,
        await dexA.getAddress(),
        await dexB.getAddress(),
        await tokenB.getAddress()
      );

      const poolAfter = await pool.getPoolBalance(await tokenA.getAddress());
      expect(poolAfter).to.be.gt(poolBefore);
      console.log(`    Pool fee earned: ${ethers.formatEther(poolAfter - poolBefore)} TKA`);
    });

    it("providers earn more after flash loan fees", async () => {
      const balBefore = await pool.getProviderBalance(await tokenA.getAddress(), owner.address);

      await executor.executeArbitrage(
        await tokenA.getAddress(),
        LOAN_AMOUNT,
        await dexA.getAddress(),
        await dexB.getAddress(),
        await tokenB.getAddress()
      );

      const balAfter = await pool.getProviderBalance(await tokenA.getAddress(), owner.address);
      expect(balAfter).to.be.gt(balBefore);
    });

    it("reverts when arbitrage is unprofitable (same price on both DEXes)", async () => {
      // Set identical prices — no spread, arbitrage loses money to fees
      await dexA.setPrice(await tokenA.getAddress(), await tokenB.getAddress(), ethers.parseEther("1.0"));
      await dexB.setPrice(await tokenB.getAddress(), await tokenA.getAddress(), ethers.parseEther("1.0"));

      await expect(
        executor.executeArbitrage(
          await tokenA.getAddress(),
          LOAN_AMOUNT,
          await dexA.getAddress(),
          await dexB.getAddress(),
          await tokenB.getAddress()
        )
      ).to.be.revertedWith("Arbitrage unprofitable after fees");
    });

    it("only owner can execute arbitrage", async () => {
      await expect(
        executor.connect(alice).executeArbitrage(
          await tokenA.getAddress(),
          LOAN_AMOUNT,
          await dexA.getAddress(),
          await dexB.getAddress(),
          await tokenB.getAddress()
        )
      ).to.be.revertedWithCustomError(executor, "OwnableUnauthorizedAccount");
    });
  });

  describe("ArbitrageExecutor — Simulation", () => {
    it("correctly predicts profitable arbitrage", async () => {
      const { expectedProfit, profitable } = await executor.simulateArbitrage(
        await tokenA.getAddress(),
        LOAN_AMOUNT,
        await dexA.getAddress(),
        await dexB.getAddress(),
        await tokenB.getAddress(),
        9
      );
      expect(profitable).to.be.true;
      expect(expectedProfit).to.be.gt(0n);
      console.log(`    Simulated profit: ${ethers.formatEther(expectedProfit)} TKA`);
    });

    it("correctly predicts unprofitable arbitrage", async () => {
      // dexA: 1 TKA = 1.0 TKB, dexB: 1 TKB = 0.99 TKA → return = 99,000 TKA < repay 100,090 TKA
      await dexA.setPrice(await tokenA.getAddress(), await tokenB.getAddress(), ethers.parseEther("1.0"));
      await dexB.setPrice(await tokenB.getAddress(), await tokenA.getAddress(), ethers.parseEther("0.99"));
      const { profitable } = await executor.simulateArbitrage(
        await tokenA.getAddress(),
        LOAN_AMOUNT,
        await dexA.getAddress(),
        await dexB.getAddress(),
        await tokenB.getAddress(),
        9
      );
      expect(profitable).to.be.false;
    });
  });
});
