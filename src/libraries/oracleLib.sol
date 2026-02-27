// SPDX-License-Identifier: MIT
pragma solidity ^0.8.18;
import { AggregatorV3Interface } from "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";

/*
 * @title DecentralizedStableCoin
 * @author Ahbab Sameer
 * @notice this contract is used t check the priceFeed for stale . if it is stale the DSCENgine  will stop all functionalities
 * we want the DSCEngine to freeze.
 *
 *
 */

library oracleLib {
    error oracleLib__stalePrice();
    uint256 private constant TIMEOUT = 3 hours;

    function staleCheckLatestRoundData(AggregatorV3Interface priceFeed)
        public
        view
        returns (uint80, int256, uint256, uint256, uint80)
    {
        (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound) =
            priceFeed.latestRoundData();

        uint256 secondsSince = block.timestamp - updatedAt;

        if (secondsSince > TIMEOUT) {
            revert oracleLib__stalePrice();
        }

        return (roundId, answer, startedAt, updatedAt, answeredInRound);
    }
}
