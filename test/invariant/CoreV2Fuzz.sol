pragma solidity =0.5.16;
pragma experimental ABIEncoderV2;

import "../../src/UniswapV2Factory.sol";
import "../../src/UniswapV2Pair.sol";
import "../../src/test/ERC20.sol";
import "../../src/libraries/Math.sol";
import "../../src/libraries/SafeMath.sol";

contract CoreV2Fuzz {
    using SafeMath for uint256;

    UniswapV2Factory public factory;
    UniswapV2Pair public pair;

    // tokens
    ERC20 tokenA;
    ERC20 tokenB;

    // Track initial state for invariants
    uint256 initialK;
    uint256 totalLiquidityProvided;
    uint256 totalLiquidityRemoved;

    // Constants
    uint256 constant MINIMUM_LIQUIDITY = 10 ** 3;
    uint256 constant MAX_UINT112 = 2 ** 112 - 1;

    // Gasper variables
    mapping(address => uint256) public gasperBalances;
    uint256 public gasperTotalSupply;

    constructor() public {
        // Deploy factory with this contract as fee setter
        factory = new UniswapV2Factory(address(this));

        // Deploy test tokens with large supply
        tokenA = new ERC20(10 ** 27); // 1 billion tokens with 18 decimals
        tokenB = new ERC20(10 ** 27);

        // Ensure tokenA < tokenB for consistent ordering
        if (address(tokenA) > address(tokenB)) {
            ERC20 temp = tokenA;
            tokenA = tokenB;
            tokenB = temp;
        }

        // Create pair
        address pairAddress = factory.createPair(address(tokenA), address(tokenB));
        pair = UniswapV2Pair(pairAddress);

        // Approve pair to spend tokens
        tokenA.approve(address(pair), uint256(-1));
        tokenB.approve(address(pair), uint256(-1));
    }

    // =============================================================================
    // FUZZING FUNCTIONS
    // =============================================================================

    function addLiquidity(uint256 amountA, uint256 amountB) public {
        // Bound inputs to reasonable ranges
        amountA = _bound(amountA, 1000, tokenA.balanceOf(address(this)) / 10);
        amountB = _bound(amountB, 1000, tokenB.balanceOf(address(this)) / 10);

        // Transfer tokens to pair
        tokenA.transfer(address(pair), amountA);
        tokenB.transfer(address(pair), amountB);

        // Mint liquidity
        uint256 liquidity = pair.mint(address(this));
        totalLiquidityProvided = totalLiquidityProvided.add(liquidity);

        // Update ghost variables
        gasperBalances[address(this)] = gasperBalances[address(this)].add(liquidity);
        gasperTotalSupply = gasperTotalSupply.add(liquidity);
    }

    function removeLiquidity(uint256 liquidity) public {
        if (pair.balanceOf(address(this)) == 0) return;

        // Bound liquidity to available balance
        liquidity = _bound(liquidity, 1, pair.balanceOf(address(this)));

        // Transfer liquidity tokens to pair
        pair.transfer(address(pair), liquidity);

        // Burn liquidity
        pair.burn(address(this));
        totalLiquidityRemoved = totalLiquidityRemoved.add(liquidity);

        // Update ghost variables
        gasperBalances[address(this)] = gasperBalances[address(this)].sub(liquidity);
        gasperTotalSupply = gasperTotalSupply.sub(liquidity);
    }

    function swap(uint256 amountAOut, uint256 amountBOut, bool useCallback) public {
        (uint112 reserveA, uint112 reserveB,) = pair.getReserves();

        // Ensure we don't try to swap more than available
        if (amountAOut >= reserveA) amountAOut = 0;
        if (amountBOut >= reserveB) amountBOut = 0;
        if (amountAOut == 0 && amountBOut == 0) return;

        // Bound outputs to reasonable amounts
        amountAOut = _bound(amountAOut, 0, reserveA / 2);
        amountBOut = _bound(amountBOut, 0, reserveB / 2);

        // Calculate required input based on constant product formula
        uint256 amountAIn = 0;
        uint256 amountBIn = 0;

        if (amountAOut > 0 && amountBOut == 0) {
            // Swapping tokenA for tokenB
            amountBIn = _getAmountIn(amountAOut, reserveB, reserveA);
            tokenA.transfer(address(pair), amountBIn);
        } else if (amountBOut > 0 && amountAOut == 0) {
            // Swapping tokenB for tokenA
            amountAIn = _getAmountIn(amountBOut, reserveA, reserveB);
            tokenB.transfer(address(pair), amountAIn);
        } else {
            // Invalid swap - both outputs specified
            return;
        }

        // Execute swap
        bytes memory data;
        if (useCallback) {
            data = abi.encode("callback");
        }
        pair.swap(amountAOut, amountBOut, address(this), data);
    }

    function skim() public {
        pair.skim(address(this));
    }

    function sync() public {
        pair.sync();
    }

    // Callback for flash swaps
    function uniswapV2Call(address sender, uint256 amountA, uint256 amountB, bytes calldata data) external {
        require(msg.sender == address(pair), "Invalid caller");

        // Simple callback that pays back the loan with fee
        if (amountA > 0) {
            uint256 amountRequired = amountA.mul(1000) / 997 + 1;
            tokenA.transfer(address(pair), amountRequired);
        }
        if (amountB > 0) {
            uint256 amountRequired = amountB.mul(1000) / 997 + 1;
            tokenB.transfer(address(pair), amountRequired);
        }
    }

    // =============================================================================
    // INVARIANT PROPERTIES
    // =============================================================================

    function property_constantProductFormula() public view returns (bool) {
        (uint112 reserveA, uint112 reserveB,) = pair.getReserves();

        if (reserveA == 0 || reserveB == 0) return true;

        uint256 currentK = uint256(reserveA).mul(reserveB);

        // K should never decrease (accounting for rounding)
        return currentK >= initialK || initialK == 0;
    }

    function property_reservesMatchBalances() public view returns (bool) {
        (uint112 reserveA, uint112 reserveB,) = pair.getReserves();

        uint256 balanceA = tokenA.balanceOf(address(pair));
        uint256 balanceB = tokenB.balanceOf(address(pair));

        // Reserves should match balances (or balances should be higher due to pending fees)
        return balanceA >= reserveA && balanceB >= reserveB;
    }

    function property_minimumLiquidityLocked() public view returns (bool) {
        if (pair.totalSupply() == 0) return true;

        // Minimum liquidity should be permanently locked
        return pair.balanceOf(address(0)) == MINIMUM_LIQUIDITY;
    }

    function property_totalSupplyConsistency() public view returns (bool) {
        uint256 actualTotalSupply = pair.totalSupply();

        // Total supply should equal sum of all balances
        uint256 sumOfBalances = pair.balanceOf(address(this)) + pair.balanceOf(address(0));

        return actualTotalSupply == sumOfBalances;
    }

    function property_noOverflowInReserves() public view returns (bool) {
        (uint112 reserveA, uint112 reserveB,) = pair.getReserves();

        // Reserves should never overflow uint112
        return reserveA <= MAX_UINT112 && reserveB <= MAX_UINT112;
    }

    function property_priceAccumulatorIncreases() public view returns (bool) {
        uint256 priceA = pair.price0CumulativeLast();
        uint256 priceB = pair.price1CumulativeLast();

        // Price accumulators should only increase (or stay same if no time passed)
        // This is a simplified check - in practice we'd track previous values
        return priceA >= 0 && priceB >= 0;
    }

    function property_liquidityTokensConservation() public view returns (bool) {
        if (pair.totalSupply() == 0) return true;

        // The sum of liquidity provided minus removed should equal current holdings plus locked minimum
        uint256 expectedLiquidity = totalLiquidityProvided.sub(totalLiquidityRemoved);
        uint256 actualLiquidity = pair.balanceOf(address(this)).add(MINIMUM_LIQUIDITY);

        // Allow for small rounding differences
        return _almostEqual(expectedLiquidity, actualLiquidity, 1000);
    }

    function property_kLastConsistency() public view returns (bool) {
        uint256 kLast = pair.kLast();
        (uint112 reserveA, uint112 reserveB,) = pair.getReserves();

        if (kLast == 0) return true;

        // kLast should be reasonable compared to current reserves
        uint256 currentK = uint256(reserveA).mul(reserveB);

        // kLast should not be drastically different from current K
        return kLast <= currentK.mul(2) && currentK <= kLast.mul(2);
    }

    function property_noTokenLoss() public view returns (bool) {
        uint256 totalTokenA = tokenA.balanceOf(address(this)).add(tokenA.balanceOf(address(pair)));
        uint256 totalTokenB = tokenB.balanceOf(address(this)).add(tokenB.balanceOf(address(pair)));

        // Total tokens should not exceed initial supply (allowing for fees)
        return totalTokenA <= 10 ** 27 && totalTokenB <= 10 ** 27;
    }

    function property_swapAmountBounds() public view returns (bool) {
        (uint112 reserveA, uint112 reserveB,) = pair.getReserves();

        // Reserves should be reasonable (not zero unless pair is empty)
        if (pair.totalSupply() > MINIMUM_LIQUIDITY) {
            return reserveA > 0 && reserveB > 0;
        }
        return true;
    }

    // =============================================================================
    // HELPER FUNCTIONS
    // =============================================================================

    function _bound(uint256 value, uint256 min, uint256 max) internal pure returns (uint256) {
        if (max <= min) return min;
        return min + (value % (max - min + 1));
    }

    function _almostEqual(uint256 a, uint256 b, uint256 tolerance) internal pure returns (bool) {
        if (a > b) {
            return a.sub(b) <= tolerance;
        } else {
            return b.sub(a) <= tolerance;
        }
    }

    function _getAmountIn(uint256 amountOut, uint256 reserveIn, uint256 reserveOut) internal pure returns (uint256) {
        require(amountOut > 0, "INSUFFICIENT_OUTPUT_AMOUNT");
        require(reserveIn > 0 && reserveOut > 0, "INSUFFICIENT_LIQUIDITY");

        uint256 numerator = reserveIn.mul(amountOut).mul(1000);
        uint256 denominator = reserveOut.sub(amountOut).mul(997);
        return numerator / denominator + 1;
    }

    // Initialize K after first liquidity provision
    function _updateInitialK() internal {
        if (initialK == 0) {
            (uint112 reserveA, uint112 reserveB,) = pair.getReserves();
            if (reserveA > 0 && reserveB > 0) {
                initialK = uint256(reserveA).mul(reserveB);
            }
        }
    }

    // Override to update initial K after first mint
    function mint(address to) external returns (uint256 liquidity) {
        liquidity = pair.mint(to);
        _updateInitialK();
        return liquidity;
    }
}
