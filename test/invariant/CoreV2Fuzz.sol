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
    uint256 initialConstant;
    uint256 totalLiquidityProvided;
    uint256 totalLiquidityRemoved;

    // Constants
    uint256 constant MINIMUM_LIQUIDITY = 10**3;
    uint256 constant MAX_UINT112 = 2**112 -1;
}
