const { ethers } = require("hardhat");

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Deploying with account:", deployer.address);

  const FlashLoanPool = await ethers.getContractFactory("FlashLoanPool");
  const pool = await FlashLoanPool.deploy();
  await pool.waitForDeployment();
  console.log("FlashLoanPool deployed to:", await pool.getAddress());

  const ArbitrageExecutor = await ethers.getContractFactory("ArbitrageExecutor");
  const executor = await ArbitrageExecutor.deploy(await pool.getAddress());
  await executor.waitForDeployment();
  console.log("ArbitrageExecutor deployed to:", await executor.getAddress());

  return { pool: await pool.getAddress(), executor: await executor.getAddress() };
}

main().catch((err) => { console.error(err); process.exit(1); });
