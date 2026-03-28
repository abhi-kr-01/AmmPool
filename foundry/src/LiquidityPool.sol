// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title LiquidityPool
 * @notice AMM liquidity pool using the constant product formula (x * y = k)
 */
contract LiquidityPool is ERC20, ReentrancyGuard {
    IERC20 public immutable tokenA;
    IERC20 public immutable tokenB;

    uint256 public reserveA;
    uint256 public reserveB;

    uint256 public constant FEE_NUMERATOR   = 997;
    uint256 public constant FEE_DENOMINATOR = 1000;
    uint256 private constant MINIMUM_LIQUIDITY = 1_000;

    event LiquidityAdded(address indexed provider, uint256 amountA, uint256 amountB, uint256 lpTokensMinted);
    event LiquidityRemoved(address indexed provider, uint256 amountA, uint256 amountB, uint256 lpTokensBurned);
    event Swap(address indexed trader, address indexed tokenIn, uint256 amountIn, address indexed tokenOut, uint256 amountOut);
    event ReservesUpdated(uint256 reserveA, uint256 reserveB);

    constructor(address _tokenA, address _tokenB) ERC20("LP Token", "LPT") {
        require(_tokenA != address(0) && _tokenB != address(0), "Zero address");
        require(_tokenA != _tokenB, "Identical tokens");
        tokenA = IERC20(_tokenA);
        tokenB = IERC20(_tokenB);
    }

    function addLiquidity(
        uint256 amountADesired,
        uint256 amountBDesired,
        uint256 amountAMin,
        uint256 amountBMin
    ) external nonReentrant returns (uint256 amountA, uint256 amountB, uint256 liquidity) {
        require(amountADesired > 0 && amountBDesired > 0, "Amounts must be > 0");

        uint256 _reserveA = reserveA;
        uint256 _reserveB = reserveB;
        uint256 _totalSupply = totalSupply();

        if (_totalSupply == 0) {
            amountA = amountADesired;
            amountB = amountBDesired;
            liquidity = _sqrt(amountA * amountB) - MINIMUM_LIQUIDITY;
            require(liquidity > 0, "Insufficient initial liquidity");
            _mint(address(0), MINIMUM_LIQUIDITY);
        } else {
            uint256 amountBOptimal = _quote(amountADesired, _reserveA, _reserveB);
            if (amountBOptimal <= amountBDesired) {
                require(amountBOptimal >= amountBMin, "Insufficient tokenB amount");
                amountA = amountADesired;
                amountB = amountBOptimal;
            } else {
                uint256 amountAOptimal = _quote(amountBDesired, _reserveB, _reserveA);
                require(amountAOptimal >= amountAMin, "Insufficient tokenA amount");
                amountA = amountAOptimal;
                amountB = amountBDesired;
            }
            uint256 liquidityA = (amountA * _totalSupply) / _reserveA;
            uint256 liquidityB = (amountB * _totalSupply) / _reserveB;
            liquidity = liquidityA < liquidityB ? liquidityA : liquidityB;
        }

        require(liquidity > 0, "Zero liquidity minted");
        require(tokenA.transferFrom(msg.sender, address(this), amountA), "TokenA transfer failed");
        require(tokenB.transferFrom(msg.sender, address(this), amountB), "TokenB transfer failed");
        _mint(msg.sender, liquidity);
        _updateReserves(_reserveA + amountA, _reserveB + amountB);
        emit LiquidityAdded(msg.sender, amountA, amountB, liquidity);
    }

    function removeLiquidity(
        uint256 lpAmount,
        uint256 amountAMin,
        uint256 amountBMin
    ) external nonReentrant returns (uint256 amountA, uint256 amountB) {
        require(lpAmount > 0, "LP amount must be > 0");
        require(balanceOf(msg.sender) >= lpAmount, "Insufficient LP balance");

        uint256 _totalSupply = totalSupply();
        amountA = (lpAmount * reserveA) / _totalSupply;
        amountB = (lpAmount * reserveB) / _totalSupply;

        require(amountA >= amountAMin, "Insufficient tokenA output");
        require(amountB >= amountBMin, "Insufficient tokenB output");
        require(amountA > 0 && amountB > 0, "Zero output amounts");

        _burn(msg.sender, lpAmount);
        _updateReserves(reserveA - amountA, reserveB - amountB);
        require(tokenA.transfer(msg.sender, amountA), "TokenA transfer failed");
        require(tokenB.transfer(msg.sender, amountB), "TokenB transfer failed");
        emit LiquidityRemoved(msg.sender, amountA, amountB, lpAmount);
    }

    function swapExactInput(
        address tokenIn,
        uint256 amountIn,
        uint256 minAmountOut
    ) external nonReentrant returns (uint256 amountOut) {
        require(amountIn > 0, "Amount must be > 0");
        require(tokenIn == address(tokenA) || tokenIn == address(tokenB), "Invalid token");

        bool isTokenA = (tokenIn == address(tokenA));
        (uint256 reserveIn, uint256 reserveOut) = isTokenA ? (reserveA, reserveB) : (reserveB, reserveA);

        amountOut = _getAmountOut(amountIn, reserveIn, reserveOut);
        require(amountOut >= minAmountOut, "Slippage: insufficient output");
        require(amountOut < reserveOut, "Insufficient pool liquidity");

        IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
        address tokenOut = isTokenA ? address(tokenB) : address(tokenA);
        IERC20(tokenOut).transfer(msg.sender, amountOut);

        _updateReserves(
            isTokenA ? reserveA + amountIn  : reserveA - amountOut,
            isTokenA ? reserveB - amountOut : reserveB + amountIn
        );
        emit Swap(msg.sender, tokenIn, amountIn, tokenOut, amountOut);
    }

    function swapExactOutput(
        address tokenIn,
        uint256 amountOut,
        uint256 maxAmountIn
    ) external nonReentrant returns (uint256 amountIn) {
        require(amountOut > 0, "Amount must be > 0");
        require(tokenIn == address(tokenA) || tokenIn == address(tokenB), "Invalid token");

        bool isTokenA = (tokenIn == address(tokenA));
        (uint256 reserveIn, uint256 reserveOut) = isTokenA ? (reserveA, reserveB) : (reserveB, reserveA);

        require(amountOut < reserveOut, "Insufficient pool liquidity");
        amountIn = _getAmountIn(amountOut, reserveIn, reserveOut);
        require(amountIn <= maxAmountIn, "Slippage: excessive input required");

        IERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
        address tokenOut = isTokenA ? address(tokenB) : address(tokenA);
        IERC20(tokenOut).transfer(msg.sender, amountOut);

        _updateReserves(
            isTokenA ? reserveA + amountIn  : reserveA - amountOut,
            isTokenA ? reserveB - amountOut : reserveB + amountIn
        );
        emit Swap(msg.sender, tokenIn, amountIn, tokenOut, amountOut);
    }

    // ── View functions ──────────────────────────────────────────

    function getSpotPrice() external view returns (uint256 price) {
        require(reserveA > 0 && reserveB > 0, "Pool is empty");
        price = (reserveB * 1e18) / reserveA;
    }

    function getSwapPrice(address tokenIn, uint256 amountIn)
        external view returns (uint256 amountOut, uint256 effectivePrice)
    {
        require(amountIn > 0, "Amount must be > 0");
        require(tokenIn == address(tokenA) || tokenIn == address(tokenB), "Invalid token");
        bool isTokenA = (tokenIn == address(tokenA));
        (uint256 rIn, uint256 rOut) = isTokenA ? (reserveA, reserveB) : (reserveB, reserveA);
        amountOut = _getAmountOut(amountIn, rIn, rOut);
        effectivePrice = (amountOut * 1e18) / amountIn;
    }

    function getPriceImpact(address tokenIn, uint256 amountIn)
        external view returns (uint256 priceImpactBps)
    {
        require(amountIn > 0 && reserveA > 0 && reserveB > 0, "Invalid state");
        bool isTokenA = (tokenIn == address(tokenA));
        (uint256 rIn, uint256 rOut) = isTokenA ? (reserveA, reserveB) : (reserveB, reserveA);
        uint256 spotBefore = (rOut * 1e18) / rIn;
        uint256 amountOut  = _getAmountOut(amountIn, rIn, rOut);
        uint256 rInAfter   = rIn  + amountIn;
        uint256 rOutAfter  = rOut - amountOut;
        uint256 spotAfter  = (rOutAfter * 1e18) / rInAfter;
        if (spotBefore > spotAfter) {
            priceImpactBps = ((spotBefore - spotAfter) * 10_000) / spotBefore;
        }
    }

    function getReserves() external view returns (uint256 _reserveA, uint256 _reserveB) {
        _reserveA = reserveA;
        _reserveB = reserveB;
    }

    function previewRemoveLiquidity(uint256 lpAmount)
        external view returns (uint256 amountA, uint256 amountB)
    {
        uint256 _totalSupply = totalSupply();
        require(_totalSupply > 0, "No liquidity");
        amountA = (lpAmount * reserveA) / _totalSupply;
        amountB = (lpAmount * reserveB) / _totalSupply;
    }

    // ── Internal helpers ────────────────────────────────────────

    function _getAmountOut(uint256 amountIn, uint256 reserveIn, uint256 reserveOut)
        internal pure returns (uint256 amountOut)
    {
        require(reserveIn > 0 && reserveOut > 0, "Insufficient liquidity");
        uint256 amountInWithFee = amountIn * FEE_NUMERATOR;
        uint256 numerator       = amountInWithFee * reserveOut;
        uint256 denominator     = (reserveIn * FEE_DENOMINATOR) + amountInWithFee;
        amountOut = numerator / denominator;
    }

    function _getAmountIn(uint256 amountOut, uint256 reserveIn, uint256 reserveOut)
        internal pure returns (uint256 amountIn)
    {
        require(reserveIn > 0 && reserveOut > 0, "Insufficient liquidity");
        require(amountOut < reserveOut, "Insufficient output reserve");
        uint256 numerator   = reserveIn * amountOut * FEE_DENOMINATOR;
        uint256 denominator = (reserveOut - amountOut) * FEE_NUMERATOR;
        amountIn = (numerator / denominator) + 1;
    }

    function _quote(uint256 amountA, uint256 _reserveA, uint256 _reserveB)
        internal pure returns (uint256 amountB)
    {
        require(amountA > 0, "Insufficient amount");
        require(_reserveA > 0 && _reserveB > 0, "Insufficient liquidity");
        amountB = (amountA * _reserveB) / _reserveA;
    }

    function _updateReserves(uint256 newReserveA, uint256 newReserveB) internal {
        reserveA = newReserveA;
        reserveB = newReserveB;
        emit ReservesUpdated(newReserveA, newReserveB);
    }

    function _sqrt(uint256 y) internal pure returns (uint256 z) {
        if (y > 3) {
            z = y;
            uint256 x = y / 2 + 1;
            while (x < z) { z = x; x = (y / x + x) / 2; }
        } else if (y != 0) {
            z = 1;
        }
    }
}
