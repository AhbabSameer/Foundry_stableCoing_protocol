// SPDX-License-Identifier: MIT
pragma solidity ^0.8.18;
import { Test } from "lib/forge-std/src/Test.sol";
import { DeployDsc } from "../../script/DeployDsc.s.sol";
import { DecentralizedStableCoin } from "../../src/DecentralizedStableCoin.sol";
import { DSCEngine } from "../../src/DSCEngine.sol";
import { HelperConfig } from "../../script/HelperConfig.s.sol";
import { ERC20Mock } from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";
import { MockV3Aggregator } from "../mocks/MockV3Aggregator.sol";

contract DscEngineTest is Test {
    DeployDsc public deployer;
    DecentralizedStableCoin public dsc;
    DSCEngine public engine;
    HelperConfig public config;
    address public ethUsdPriceFeed;
    address public btcUsdPriceFeed;
    address public weth;

    address public USER = makeAddr("user");
    address public LIQUIDATOR = makeAddr("liquidator");
    uint256 public constant AMOUNT_COLLATERAL = 100 ether;
    uint256 public constant STARTING_ERC_20_BALANCE = 100 ether;
    uint256 public constant LIQUIDATOR_STARTING_BALANCE = 100 ether;

    function setUp() public {
        deployer = new DeployDsc();
        (dsc, engine, config) = deployer.run();
        (ethUsdPriceFeed, btcUsdPriceFeed, weth,,) = config.activeNetworkConfig();

        ERC20Mock(weth).mint(USER, STARTING_ERC_20_BALANCE);
    }

    /////////////////
    // CONSTRUCTORS TEST
    /////////////////

    address[] public tokenAddresses;
    address[] public pricefeedAddresses;

    function testRevertsIfTokenLengthDosentMatchPriceFeed() public {
        tokenAddresses.push(weth);
        pricefeedAddresses.push(ethUsdPriceFeed);
        pricefeedAddresses.push(btcUsdPriceFeed);

        vm.expectRevert(DSCEngine.DSCEngine__tokenAddressesAndPriceFeedAddressesMustBeTheSameLength.selector);
        new DSCEngine(tokenAddresses, pricefeedAddresses, address(dsc));
    }

    /////////////////
    // PRICE FEEDS
    /////////////////

    function testGetUsdValue() public view {
        uint256 ethAmount = 15e18;
        uint256 expectedAmount = 30_000e18;

        uint256 actualAmount = engine.getUsdValue(weth, ethAmount);

        assertEq(actualAmount, expectedAmount);
    }

    function testGetAmountFromUsd() public {
        uint256 usdAmount = 100 ether;
        uint256 expectedWeth = 0.05 ether;
        uint256 actualWeth = engine.getTokenAmountFromUsd(weth, usdAmount);
        assertEq(expectedWeth, actualWeth);
    }

    /////////////////
    // DEPOSIT COLLATERAL TESTS
    /////////////////

    modifier depositedCollateral() {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);
        engine.depositCollateral(weth, AMOUNT_COLLATERAL);
        vm.stopPrank();
        _;
    }

    function testRevertsIfCollateralIsZero() public {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);
        vm.expectRevert(DSCEngine.DSCEngine__AmountMustBeMoreThanZero.selector);
        engine.depositCollateral(weth, 0);
        vm.stopPrank();
    }

    function testRevertsWithUnapprovedCollateral() public {
        ERC20Mock ranToken = new ERC20Mock();
        vm.startPrank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__tokenNotAllowed.selector);
        engine.depositCollateral(address(ranToken), AMOUNT_COLLATERAL);
        vm.stopPrank();
    }

    function testCanDepositCollateralAndGetAccountInfo() public depositedCollateral {
        (uint256 totalDscMinted, uint256 collateralValueInUsd) = engine.getAccountInformation(USER);

        uint256 expectedTotalDscMinted = 0;
        uint256 expectedDepositAmount = engine.getTokenAmountFromUsd(weth, collateralValueInUsd);

        assertEq(totalDscMinted, expectedTotalDscMinted);
        assertEq(AMOUNT_COLLATERAL, expectedDepositAmount);
    }

    function depositCollateralUpdatesMapping() public depositedCollateral {
        uint256 deposited = engine.getCollateralValueOfUser(USER, weth);
        assertEq(deposited, AMOUNT_COLLATERAL);
    }

    function testDepositCollateralEmitsEvents() public {
        vm.startPrank(USER);
        ERC20Mock(weth).approve(address(engine), AMOUNT_COLLATERAL);
        vm.expectEmit(true, true, true, true);
        emit DSCEngine.CollateralDeposited(USER, weth, AMOUNT_COLLATERAL);
        engine.depositCollateral(weth, AMOUNT_COLLATERAL);
        vm.stopPrank();
    }

    /////////////////
    // MINT DSC TESTS
    /////////////////

    function testDscIsMinted() public depositedCollateral {
        //arrange
        uint256 amountToMint = 1e18;

        //act
        vm.prank(USER);
        engine.mintDsc(amountToMint);

        //assert
        uint256 actualUserDsc = dsc.balanceOf(USER);
        (uint256 totalDscMinted,) = engine.getAccountInformation(USER);
        assertEq(actualUserDsc, totalDscMinted);
        assertEq(totalDscMinted, amountToMint);
    }

    function testMintRevertsIfHealthFactorIsBroken() public depositedCollateral {
        uint256 amountToMint = 1_000_000e18;

        vm.prank(USER);
        vm.expectRevert();
        engine.mintDsc(amountToMint);
    }

    function testDscMintFailsIfAmountlessThanZero() public depositedCollateral {
        uint256 amountToMint = 0;

        vm.prank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__AmountMustBeMoreThanZero.selector);
        engine.mintDsc(amountToMint);
    }

    /////////////////
    // BURN DSC TESTS
    /////////////////

    function testBurnDscSucceeds() public depositedCollateral {
        //arrange
        uint256 dscAmount = 1e18;

        //act
        vm.startPrank(USER);
        engine.mintDsc(dscAmount);
        uint256 balanceBeforeBurn = dsc.balanceOf(USER);

        dsc.approve(address(engine), dscAmount);
        engine.burnDsc(dscAmount);
        uint256 balanceAfterBurn = dsc.balanceOf(USER);
        vm.stopPrank();

        //assert
        assertEq(balanceBeforeBurn - dscAmount, balanceAfterBurn);
    }

    function testBurnRevertsIfAmountIsZero() public depositedCollateral {
        uint256 amountToBurn = 0;

        vm.startPrank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__AmountMustBeMoreThanZero.selector);
        engine.burnDsc(amountToBurn);
        vm.stopPrank();
    }

    /////////////////
    // REDEEM COLLATERAL TESTS
    /////////////////

    function testRedeemCollateralSucceeds() public depositedCollateral {
        uint256 amountToRedeem = AMOUNT_COLLATERAL / 2;

        vm.startPrank(USER);
        engine.redeemCollateral(weth, amountToRedeem);
        vm.stopPrank();

        uint256 remainingUserCollateral = engine.getCollateralValueOfUser(USER, weth);
        uint256 expectedRemainingCollateral = AMOUNT_COLLATERAL - amountToRedeem;
        uint256 userWethBalance = ERC20Mock(weth).balanceOf(USER);

        assertEq(remainingUserCollateral, expectedRemainingCollateral);
        assertEq(userWethBalance, STARTING_ERC_20_BALANCE - AMOUNT_COLLATERAL + amountToRedeem);
    }

    function testRedeemCollateralRevertsIfAmountIsZero() public depositedCollateral {
        //arrange
        uint256 amountToRedeem = 0;

        //act
        vm.startPrank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__AmountMustBeMoreThanZero.selector);

        //assert
        engine.redeemCollateral(weth, amountToRedeem);
        vm.stopPrank();
    }

    function testRedeemCollateralFailsIfTooMuch() public depositedCollateral {
        //arrange
        uint256 amountToRedeem = AMOUNT_COLLATERAL + 1000;

        //act & assert
        vm.startPrank(USER);
        vm.expectRevert();
        engine.redeemCollateral(weth, amountToRedeem);
        vm.stopPrank();
    }

    function testRedeemCollateralBreaksHealthFactor() public depositedCollateral {
        //arrange
        uint256 amountToMint = engine.getTokenAmountFromUsd(weth, AMOUNT_COLLATERAL * 2);
        vm.startPrank(USER);
        engine.mintDsc(amountToMint);

        uint256 amountToRedeem = AMOUNT_COLLATERAL;

        //act & assert
        vm.expectRevert(abi.encodeWithSelector(DSCEngine.DSCEngine__BreakHealthFactor.selector, 0));
        engine.redeemCollateral(weth, amountToRedeem);
        vm.stopPrank();
    }

    /////////////////
    // LIQUIDATE TESTS
    /////////////////

    function testLiquidateRevertsIfAmountLessThanZero() public depositedCollateral {
        uint256 debtToLiquidate = 0;

        vm.startPrank(USER);
        vm.expectRevert(DSCEngine.DSCEngine__AmountMustBeMoreThanZero.selector);
        engine.liquidate(weth, USER, debtToLiquidate);
        vm.stopPrank();
    }

    function testLiquidateShouldRevertIfHealthFactorIsGood() public depositedCollateral {
        //arrange
        uint256 amountToMint = engine.getTokenAmountFromUsd(weth, AMOUNT_COLLATERAL);
        uint256 debtToLiquidate = 1e18;

        //act & assert
        vm.startPrank(USER);
        engine.mintDsc(amountToMint);
        uint256 healthFactor = engine.getHealthFactor(USER);

        vm.expectRevert(abi.encodeWithSelector(DSCEngine.DSCEngine__HealthFactorIsOkay.selector, healthFactor));
        engine.liquidate(weth, USER, debtToLiquidate);
        vm.stopPrank();
    }

    //helper function to test liquidation
    function _makeUserUnhealthy() internal {
        MockV3Aggregator(ethUsdPriceFeed).updateAnswer(1000e8);
    }

    function testLiquidationWorks() public depositedCollateral {
        //arrange
        uint256 amountToMint = 90_000e18;

        //assert & act
        vm.prank(USER);
        engine.mintDsc(amountToMint);

        _makeUserUnhealthy();

        uint256 debtToCover = amountToMint / 2;
        ERC20Mock(weth).mint(LIQUIDATOR, LIQUIDATOR_STARTING_BALANCE);

        vm.startPrank(LIQUIDATOR);
        ERC20Mock(weth).approve(address(engine), LIQUIDATOR_STARTING_BALANCE);
        engine.depositCollateral(weth, AMOUNT_COLLATERAL);
        engine.mintDsc(debtToCover);
        dsc.approve(address(engine), debtToCover);

        uint256 startingUserHealthFactor = engine.getHealthFactor(USER);
        engine.liquidate(weth, USER, debtToCover);

        uint256 endingUserHealthFactor = engine.getHealthFactor(USER);
        vm.stopPrank();

        assertGt(endingUserHealthFactor, startingUserHealthFactor);
    }

    function testLiquidatorReceivesBonus() public depositedCollateral {
        //arrange
        uint256 amountToMint = 90_000e18;

        vm.prank(USER);
        engine.mintDsc(amountToMint);

        _makeUserUnhealthy();

        uint256 debtToCover = amountToMint / 2;
        ERC20Mock(weth).mint(LIQUIDATOR, LIQUIDATOR_STARTING_BALANCE);

        //act & assert
        vm.startPrank(LIQUIDATOR);
        ERC20Mock(weth).approve(address(engine), LIQUIDATOR_STARTING_BALANCE);
        engine.depositCollateral(weth, AMOUNT_COLLATERAL);
        engine.mintDsc(debtToCover);
        dsc.approve(address(engine), debtToCover);

        uint256 startingLiquidatorBalance = ERC20Mock(weth).balanceOf(LIQUIDATOR);

        engine.liquidate(weth, USER, debtToCover);

        uint256 endingUserBalance = ERC20Mock(weth).balanceOf(LIQUIDATOR);
        vm.stopPrank();

        assertGt(endingUserBalance, startingLiquidatorBalance);
    }

    function testLiquidateRevertsIfHealthFactorNotImproved() public depositedCollateral {
        uint256 amountToMint = 90_000e18;

        vm.prank(USER);
        engine.mintDsc(amountToMint);

        _makeUserUnhealthy();

        uint256 debtToCover = 1;
        ERC20Mock(weth).mint(LIQUIDATOR, LIQUIDATOR_STARTING_BALANCE);

        vm.startPrank(LIQUIDATOR);
        ERC20Mock(weth).approve(address(engine), LIQUIDATOR_STARTING_BALANCE);
        engine.depositCollateral(weth, AMOUNT_COLLATERAL);
        engine.mintDsc(debtToCover);
        dsc.approve(address(engine), debtToCover);

        vm.expectRevert(DSCEngine.DSCEngine__HealthFactorNotImproved.selector);
        engine.liquidate(weth, USER, debtToCover);
        vm.stopPrank();
    }

    function testLiquidatorMustRemainHealthy() public depositedCollateral {
        //arrange
        uint256 amountToMint = 90_000e18;
        uint256 liquidatorAmountToMint = 45_000e18;
        vm.prank(USER);
        engine.mintDsc(amountToMint);

        _makeUserUnhealthy();

        uint256 debtToCover = amountToMint / 2;
        ERC20Mock(weth).mint(LIQUIDATOR, LIQUIDATOR_STARTING_BALANCE);

        vm.startPrank(LIQUIDATOR);
        ERC20Mock(weth).approve(address(engine), LIQUIDATOR_STARTING_BALANCE);
        engine.depositCollateral(weth, AMOUNT_COLLATERAL);

        engine.mintDsc(liquidatorAmountToMint);

        MockV3Aggregator(ethUsdPriceFeed).updateAnswer(500e8);

        dsc.approve(address(engine), debtToCover);

        vm.expectRevert();
        engine.liquidate(weth, USER, debtToCover);
        vm.stopPrank();
    }
}
