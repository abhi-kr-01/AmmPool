// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../src/TokenA.sol";
import "../src/TokenB.sol";
import "../src/LiquidityPool.sol";

contract DeployAll is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deployer address:", deployer);
        console.log("Deployer balance:", deployer.balance);

        vm.startBroadcast(deployerPrivateKey);

        TokenA tokenA = new TokenA("Mock USDC", "mUSDC", 6, 1_000_000);
        console.log("TokenA deployed at:", address(tokenA));

        TokenB tokenB = new TokenB("Mock WETH", "mWETH", 18, 1_000_000);
        console.log("TokenB deployed at:", address(tokenB));

        LiquidityPool pool = new LiquidityPool(address(tokenA), address(tokenB));
        console.log("LiquidityPool deployed at:", address(pool));

        vm.stopBroadcast();

        string memory json = string(abi.encodePacked(
            '{\n',
            '  "TokenA": "',   vm.toString(address(tokenA)), '",\n',
            '  "TokenB": "',   vm.toString(address(tokenB)), '",\n',
            '  "LiquidityPool": "', vm.toString(address(pool)), '"\n',
            '}'
        ));
        vm.writeFile("./deployments.json", json);
        console.log("Addresses saved to deployments.json");
    }
}
