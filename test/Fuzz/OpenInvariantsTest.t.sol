/* // SPDX-License-Identifier: MIT
pragma solidity ^0.8.18;
import { Test } from "lib/forge-std/src/Test.sol";
import { DeployDsc } from "../../script/DeployDsc.s.sol";
import { DecentralizedStableCoin } from "../../src/DecentralizedStableCoin.sol";
import { DSCEngine } from "../../src/DSCEngine.sol";
import { HelperConfig } from "../../script/HelperConfig.s.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract OpenInvariantsTest is Test {
    DeployDsc public deployer;
    DSCEngine public engine;
    DecentralizedStableCoin public dsc;
    HelperConfig public config;
    address weth;
    address wbtc;

    function setUp() external {
        deployer = new DeployDsc();
        (dsc, engine, config) = deployer.run();
        (,, weth, wbtc,) = config.activeNetworkConfig();
        targetContract(address(engine));
    }

    function invariant_protocolMustHaveMoreValueThanTheTotalSupply() public view {
        uint256 totalSupply = dsc.totalSupply();
        uint256 totalWethDeposited = IERC20(weth).balanceOf(address(engine));
        uint256 totalWbtcDeposited = IERC20(wbtc).balanceOf(address(engine));

        uint256 wethValue = engine.getUsdValue(address(weth), totalWethDeposited);
        uint256 wbtcValue = engine.getUsdValue(address(wbtc), totalWbtcDeposited);

        assert(wethValue + wbtcValue >= totalSupply);
    }
}

 */