pragma solidity =0.5.16;
pragma experimental ABIEncoderV2;

import "../../src/UniswapV2Factory.sol";
import "../../src/UniswapV2Pair.sol";
import "../../src/test/ERC20.sol";
import "../../src/libraries/Math.sol";
import "../../src/libraries/SafeMath.sol";

contract CoreV2Fuzz {
    using SafeMath for uint256;
}
