// SPDX-License-Identifier: MIT
pragma solidity ^0.8.18;

import { DecentralizedStableCoin } from "./DecentralizedStablecoin.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { AggregatorV3Interface } from "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";
import { oracleLib } from "./libraries/oracleLib.sol";

/*
 * @title DSCEngine
 * @author Ahbab Sameer
 * The system is designed to be as. minimum as possible and have the token maintain a 1 token == 1 dollar
 * this has the properties of
 * 1. Exogenous Collateral
 * 2. Algorithmic Supply Control
 * 3. Pegged to USD
 *
 * It is similar to DAI with no governance fees nd was only backed by WETH,WBTC
 * @notice This contract is the core of the DSC system.it handles all the logic for minting and redeeming and well s depositing and drawing collateral.
 *
 * @notice this is looseley based on the MakerDAO system.
 *
 * Our DSC system should be over collateralized. the value of the collateral should not be <= the dollar backed value of all Dsc
 */

contract DSCEngine is ReentrancyGuard {
    /////////////////
    // Errors
    /////////////////
    error DSCEngine__AmountMustBeMoreThanZero();
    error DSCEngine__tokenAddressesAndPriceFeedAddressesMustBeTheSameLength();
    error DSCEngine__tokenNotAllowed();
    error DSCEngine__TransferFailed();
    error DSCEngine__BreakHealthFactor(uint256 healthFactor);
    error DSCEngine__MintFailed();
    error DSCEngine__HealthFactorIsOkay(uint256 userHealthFactor);
    error DSCEngine__HealthFactorNotImproved();

    /////////////////
    // types
    /////////////////
    using oracleLib for AggregatorV3Interface;

    /////////////////
    // State Variables
    /////////////////
    uint256 private constant ADDITIONAL_FEED_PRECISION = 1e10;
    uint256 private constant PRECISION = 1e18;
    uint256 private constant LIQUIDATION_THRESHOLD = 50;
    uint256 private constant LIQUIDATION_PRECISION = 100;
    uint256 private constant MIN_HEALTH_FACTOR = 1e18;
    uint256 private constant LIQUIDATION_BONUS = 10;
    uint256 latestRoundData;

    mapping(address token => address priceFeed) private s_priceFeeds;
    mapping(address user => mapping(address token => uint256 amount)) private s_collateralDeposited;
    mapping(address user => uint256 amountDscMinted) private s_DscMinted;

    address[] private s_collateralTokens;
    DecentralizedStableCoin private immutable i_dsc;

    /////////////////
    // Events
    /////////////////
    event CollateralDeposited(address indexed user, address indexed token, uint256 amount);
    event CollateralRedeemed(
        address indexed redeemedFrom, address indexed redeemedTo, uint256 amount, address indexed token
    );

    /////////////////
    // Modifiers
    /////////////////

    modifier moreThanZero(uint256 _amount) {
        if (_amount == 0) {
            revert DSCEngine__AmountMustBeMoreThanZero();
        }
        _;
    }

    modifier isAllowedToken(address _token) {
        if (s_priceFeeds[_token] == address(0)) {
            revert DSCEngine__tokenNotAllowed();
        }
        _;
    }

    constructor(address[] memory tokenAddresses, address[] memory priceFeedAddresses, address dscAddress) {
        //USD. price feeds
        if (tokenAddresses.length != priceFeedAddresses.length) {
            revert DSCEngine__tokenAddressesAndPriceFeedAddressesMustBeTheSameLength();
        }
        i_dsc = DecentralizedStableCoin(dscAddress);

        for (uint256 i = 0; i < tokenAddresses.length; i++) {
            s_priceFeeds[tokenAddresses[i]] = priceFeedAddresses[i];

            s_collateralTokens.push(tokenAddresses[i]);
        }
    }

    /////////////////
    // Functions External
    /////////////////

    /*
     * @param tokenCollateralAddress the address of the collateral token to deposit
     * @param amountCollateral the amount of collateral to deposit
     * @param amountDscToMint the amount of Dsc to mint
     * @notice this function will deposit your cillateral and mint your dsc in one transaction
     */
    function depositCollateralAndMintDsc(
        address tokenCollateralAddress,
        uint256 amountCollateral,
        uint256 amountDscToMint
    )
        public
    {
        depositCollateral(tokenCollateralAddress, amountCollateral);
        mintDsc(amountDscToMint);
    }

    /*
     * Follows CEI "checks effects interactions" pattern
     *@param collateralAddress the address of the collateral to deposit
     *@param amountCollateral the amount of collateral to deposit
     */
    function depositCollateral(
        address tokenCollatteralAddress,
        uint256 amountCollateral
    )
        public
        moreThanZero(amountCollateral)
        isAllowedToken(tokenCollatteralAddress)
        nonReentrant
    {
        s_collateralDeposited[msg.sender][tokenCollatteralAddress] += amountCollateral;
        emit CollateralDeposited(msg.sender, tokenCollatteralAddress, amountCollateral);

        bool success = IERC20(tokenCollatteralAddress).transferFrom(msg.sender, address(this), amountCollateral);

        if (!success) {
            revert DSCEngine__TransferFailed();
        }
    }

    //in order to redeem collateral their health factor must be greater than 1
    function redeemCollateral(
        address tokenCollateralAddress,
        uint256 amountCollateral
    )
        public
        moreThanZero(amountCollateral)
        nonReentrant
    {
        _redeemCollateral(tokenCollateralAddress, amountCollateral, msg.sender, msg.sender);
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    /*
     * @param tokenCollateralAddress the address of the collateral token to redeem
     * @param amountCollateral the amount of collateral to redeem
     * @param amountDscToBurn the amount of Dsc to burn
     * this function burns dsc and redeems the collateral in one transaction
     */
    function redeemCollateralForDsc(
        address tokenCollateralAddress,
        uint256 amountCollateral,
        uint256 amountDscToBurn
    )
        external
    {
        burnDsc(amountDscToBurn);
        redeemCollateral(tokenCollateralAddress, amountCollateral);
    }

    /*
     * Follows CEI "checks effects interactions" pattern
     * @param amountDscToMint the amount of Dsc to mint
     * @notice the user must have more than 150% collateral in order to mint Dsc
     */
    function mintDsc(uint256 amountDscToMint) public moreThanZero(amountDscToMint) nonReentrant {
        s_DscMinted[msg.sender] += amountDscToMint;

        _revertIfHealthFactorIsBroken(msg.sender);

        bool minted = i_dsc.mint(msg.sender, amountDscToMint);
        if (!minted) {
            revert DSCEngine__MintFailed();
        }
    }

    function burnDsc(uint256 _amount) public moreThanZero(_amount) {
        _burnDsc(_amount, msg.sender, msg.sender);
        _revertIfHealthFactorIsBroken(msg.sender);
    }

    //if someone if someone is almost collateralized we will pay you to liquify them
    /*
     * @param collateral the erc20 address to liquidate from the user
     * @param user the address of the user to liquidate
     * @param debtToCover the amount of Dsc to cover in the liquidation
     * @notice you can partially liquidate the user.
     * @notice you will get a liquidation bonus for for taking the users funds
     * @notice this function assumes the protocol is 200% over collateralized on order for this to work
     * @notice a known bug would be if the protocol were 100% or less collateralized , then then we wouldnt be able to incentive the liquidators
     * For example, it the price of the collateral plummet before anyone could be liquidated
     *
     *Follows CEI
     */
    function liquidate(
        address collateral,
        address user,
        uint256 debtToCover
    )
        external
        moreThanZero(debtToCover)
        nonReentrant
    {
        uint256 startingUserHealthFactor = _healthFactor(user);
        if (startingUserHealthFactor >= MIN_HEALTH_FACTOR) {
            revert DSCEngine__HealthFactorIsOkay(startingUserHealthFactor);
        }

        uint256 tokenAmountFromDebtCovered = getTokenAmountFromUsd(collateral, debtToCover);

        uint256 bonusCollateral = (tokenAmountFromDebtCovered * LIQUIDATION_BONUS) / LIQUIDATION_PRECISION;

        uint256 totalCollateralToRedeem = tokenAmountFromDebtCovered + bonusCollateral;

        _redeemCollateral(collateral, totalCollateralToRedeem, user, msg.sender);
        _burnDsc(debtToCover, user, msg.sender);

        uint256 endingUserHealthFactor = _healthFactor(user);

        if (endingUserHealthFactor <= startingUserHealthFactor) {
            revert DSCEngine__HealthFactorNotImproved();
        }

        _revertIfHealthFactorIsBroken(msg.sender);
    }

    function getHealthFactor(address user) external view returns (uint256) {
        return _healthFactor(user);
    }

    /////////////////
    // Functions Internal & Private
    /////////////////

    /*
     @dev low-level internal function do not call unless function calling it is checking health facter is broken or not
     */
    function _burnDsc(uint256 amountDscToBurn, address onBehalfOf, address dscFrom) private {
        s_DscMinted[onBehalfOf] -= amountDscToBurn;
        bool success = i_dsc.transferFrom(dscFrom, address(this), amountDscToBurn);
        if (!success) {
            revert DSCEngine__TransferFailed();
        }
        i_dsc.burn(amountDscToBurn);
    }

    function _redeemCollateral(
        address tokenCollateralAddress,
        uint256 amountCollateral,
        address from,
        address to
    )
        private
    {
        s_collateralDeposited[from][tokenCollateralAddress] -= amountCollateral;
        emit CollateralRedeemed(from, to, amountCollateral, tokenCollateralAddress);

        bool success = IERC20(tokenCollateralAddress).transfer(to, amountCollateral);

        if (!success) {
            revert DSCEngine__TransferFailed();
        }
    }

    function _getAccountInformation(address user)
        private
        view
        returns (uint256 totalDscMinted, uint256 totalCollateralInUsd)
    {
        totalDscMinted = s_DscMinted[user];
        totalCollateralInUsd = getAccountCollateralValue(user);
    }

    /*
     * @param user the address of the user to check the health factor for
     * @return the health factor of the user
     * @notice the health factor is calculated as (total value of collateral / total value of Dsc minted) * 100
     * if the health factor is below 150, the user can be liquidated
     */

    function _healthFactor(address user) private view returns (uint256) {
        (uint256 totalDscMinted, uint256 collateralValueInUsd) = _getAccountInformation(user);

        if (totalDscMinted == 0) return type(uint256).max;

        uint256 collateralAdjustedForThreshold = (collateralValueInUsd * LIQUIDATION_THRESHOLD) / LIQUIDATION_PRECISION;

        return (collateralAdjustedForThreshold * PRECISION) / totalDscMinted;
    }

    function _revertIfHealthFactorIsBroken(address user) internal view {
        uint256 userHealthFactor = _healthFactor(user);

        if (userHealthFactor < MIN_HEALTH_FACTOR) {
            revert DSCEngine__BreakHealthFactor(userHealthFactor);
        }
    }

    /////////////////
    // Functions Public & External View & Getter functions
    /////////////////

    function getAccountCollateralValue(address user) public view returns (uint256 totalCollateralInUsd) {
        for (uint256 i = 0; i < s_collateralTokens.length; i++) {
            address token = s_collateralTokens[i];
            uint256 amount = s_collateralDeposited[user][token];
            totalCollateralInUsd += getUsdValue(token, amount);
        }
        return totalCollateralInUsd;
    }

    function getUsdValue(address token, uint256 amount) public view returns (uint256) {
        AggregatorV3Interface priceFeed = AggregatorV3Interface(s_priceFeeds[token]);
        (, int256 price,,,) = priceFeed.staleCheckLatestRoundData();

        return ((uint256(price) * ADDITIONAL_FEED_PRECISION * amount)) / PRECISION;
    }

    function getTokenAmountFromUsd(address collateral, uint256 usdAmountInWei) public view returns (uint256) {
        AggregatorV3Interface priceFeeds = AggregatorV3Interface(s_priceFeeds[collateral]);
        (, int256 price,,,) = priceFeeds.staleCheckLatestRoundData();
        return (usdAmountInWei * PRECISION) / (uint256(price) * ADDITIONAL_FEED_PRECISION);
    }

    function getAccountInformation(address user)
        external
        view
        returns (uint256 totalDscMinted, uint256 totalCollateralInUsd)
    {
        (totalDscMinted, totalCollateralInUsd) = _getAccountInformation(user);
    }

    function getCollateralValueOfUser(address user, address token) public view returns (uint256) {
        return s_collateralDeposited[user][token];
    }

    function getCollateralTokens() external view returns (address[] memory) {
        return s_collateralTokens;
    }

    function getCollateralTokenPriceFeed(address token) external view returns (address) {
        return s_priceFeeds[token];
    }
}

