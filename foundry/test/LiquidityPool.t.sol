// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/TokenA.sol";
import "../src/TokenB.sol";
import "../src/LiquidityPool.sol";

/**
 * @title LiquidityPoolTest
 * @notice Full test suite: mint → approve → addLiquidity → swap → removeLiquidity
 *
 * Run: forge test -vvvv
 */
contract LiquidityPoolTest is Test {
    TokenA       tokenA;
    TokenB       tokenB;
    LiquidityPool pool;

    address alice = makeAddr("alice");
    address bob   = makeAddr("bob");

    uint256 constant INITIAL_A = 1_000_000 * 1e6;  // 1M mUSDC (6 decimals)
    uint256 constant INITIAL_B = 1_000_000 * 1e18; // 1M mWETH (18 decimals)

    function setUp() public {
        // Deploy tokens
        tokenA = new TokenA("Mock USDC", "mUSDC", 6,  1_000_000);
        tokenB = new TokenB("Mock WETH", "mWETH", 18, 1_000_000);
        pool   = new LiquidityPool(address(tokenA), address(tokenB));

        // Fund alice and bob
        tokenA.transfer(alice, 100_000 * 1e6);
        tokenB.transfer(alice, 100_000 * 1e18);
        tokenA.transfer(bob,   10_000  * 1e6);
        tokenB.transfer(bob,   10_000  * 1e18);
    }

    // ── Add Liquidity ────────────────────────────────────────────

    function test_AddLiquidity_FirstDeposit() public {
        uint256 aAmt = 1000 * 1e6;
        uint256 bAmt = 500  * 1e18;

        vm.startPrank(alice);
        tokenA.approve(address(pool), aAmt);
        tokenB.approve(address(pool), bAmt);

        (uint256 usedA, uint256 usedB, uint256 lp) =
            pool.addLiquidity(aAmt, bAmt, 0, 0);

        assertEq(usedA, aAmt);
        assertEq(usedB, bAmt);
        assertGt(lp, 0);
        assertEq(pool.balanceOf(alice), lp);
        vm.stopPrank();
    }

    function test_AddLiquidity_SubsequentDeposit() public {
        _aliceAddLiquidity(1000 * 1e6, 500 * 1e18);

        uint256 aAmt = 200 * 1e6;
        uint256 bAmt = 100 * 1e18;

        vm.startPrank(bob);
        tokenA.approve(address(pool), aAmt);
        tokenB.approve(address(pool), bAmt);
        (,, uint256 lp) = pool.addLiquidity(aAmt, bAmt, 0, 0);
        assertGt(lp, 0);
        vm.stopPrank();
    }

    // ── Swap ─────────────────────────────────────────────────────

    function test_SwapExactInput_AtoB() public {
        _aliceAddLiquidity(1000 * 1e6, 500 * 1e18);

        uint256 amtIn = 100 * 1e6;
        vm.startPrank(bob);
        tokenA.approve(address(pool), amtIn);
        uint256 before = tokenB.balanceOf(bob);
        uint256 out = pool.swapExactInput(address(tokenA), amtIn, 1);
        assertGt(out, 0);
        assertEq(tokenB.balanceOf(bob), before + out);
        vm.stopPrank();
    }

    function test_SwapExactInput_BtoA() public {
        _aliceAddLiquidity(1000 * 1e6, 500 * 1e18);

        uint256 amtIn = 10 * 1e18;
        vm.startPrank(bob);
        tokenB.approve(address(pool), amtIn);
        uint256 before = tokenA.balanceOf(bob);
        uint256 out = pool.swapExactInput(address(tokenB), amtIn, 1);
        assertGt(out, 0);
        assertEq(tokenA.balanceOf(bob), before + out);
        vm.stopPrank();
    }

    function test_SwapExactOutput() public {
        _aliceAddLiquidity(1000 * 1e6, 500 * 1e18);

        uint256 desiredOut = 10 * 1e18;
        vm.startPrank(bob);
        tokenA.approve(address(pool), type(uint256).max);
        uint256 before = tokenB.balanceOf(bob);
        pool.swapExactOutput(address(tokenA), desiredOut, type(uint256).max);
        assertEq(tokenB.balanceOf(bob), before + desiredOut);
        vm.stopPrank();
    }

    function test_Swap_SlippageReverts() public {
        _aliceAddLiquidity(1000 * 1e6, 500 * 1e18);

        uint256 amtIn = 100 * 1e6;
        vm.startPrank(bob);
        tokenA.approve(address(pool), amtIn);
        // Demand more than possible — must revert
        vm.expectRevert("Slippage: insufficient output");
        pool.swapExactInput(address(tokenA), amtIn, type(uint256).max);
        vm.stopPrank();
    }

    // ── Remove Liquidity ─────────────────────────────────────────

    function test_RemoveLiquidity() public {
        _aliceAddLiquidity(1000 * 1e6, 500 * 1e18);

        uint256 lpBal = pool.balanceOf(alice);
        uint256 half  = lpBal / 2;

        vm.startPrank(alice);
        uint256 beforeA = tokenA.balanceOf(alice);
        uint256 beforeB = tokenB.balanceOf(alice);
        (uint256 outA, uint256 outB) = pool.removeLiquidity(half, 0, 0);
        assertGt(outA, 0);
        assertGt(outB, 0);
        assertEq(tokenA.balanceOf(alice), beforeA + outA);
        assertEq(tokenB.balanceOf(alice), beforeB + outB);
        vm.stopPrank();
    }

    // ── Price / Views ─────────────────────────────────────────────

    function test_SpotPrice() public {
        _aliceAddLiquidity(1000 * 1e6, 500 * 1e18);
        uint256 price = pool.getSpotPrice();
        assertGt(price, 0);
    }

    function test_PriceImpact() public {
        _aliceAddLiquidity(1000 * 1e6, 500 * 1e18);
        uint256 impact = pool.getPriceImpact(address(tokenA), 100 * 1e6);
        assertGt(impact, 0);
        console.log("Price impact (bps):", impact);
    }

    function test_PreviewRemoveLiquidity() public {
        _aliceAddLiquidity(1000 * 1e6, 500 * 1e18);
        uint256 lp = pool.balanceOf(alice);
        (uint256 a, uint256 b) = pool.previewRemoveLiquidity(lp);
        assertGt(a, 0);
        assertGt(b, 0);
    }

    // ── Helpers ───────────────────────────────────────────────────

    function _aliceAddLiquidity(uint256 aAmt, uint256 bAmt) internal {
        vm.startPrank(alice);
        tokenA.approve(address(pool), aAmt);
        tokenB.approve(address(pool), bAmt);
        pool.addLiquidity(aAmt, bAmt, 0, 0);
        vm.stopPrank();
    }
}
