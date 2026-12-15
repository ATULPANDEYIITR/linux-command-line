"use strict";

/*
 * DevOps Fundamentals Assessment
 * Evaluates collaboration, delivery performance,
 * reliability, and automation maturity.
 */

const readline = require("node:readline");

function validateNumber(value, field) {
    const number = Number(value);

    if (
        value.trim() === "" ||
        !Number.isFinite(number) ||
        number < 0
    ) {
        throw new Error(
            `${field} must be a finite, non-negative number.`
        );
    }

    return number;
}

function assessDevOps(
    deployments,
    leadTime,
    failureRate,
    mttr,
    automatedStages,
    totalStages,
    sharedPractices
) {
    const values = {
        deployments: validateNumber(deployments, "Deployments"),
        leadTime: validateNumber(leadTime, "Lead time"),
        failureRate: validateNumber(failureRate, "Failure rate"),
        mttr: validateNumber(mttr, "MTTR"),
        automated: validateNumber(automatedStages, "Automated stages"),
        total: validateNumber(totalStages, "Total stages"),
        practices: validateNumber(sharedPractices, "Shared practices")
    };

    if (values.failureRate > 100) {
        throw new Error("Failure rate cannot exceed 100%.");
    }

    if (values.automated > values.total) {
        throw new Error(
            "Automated stages cannot exceed total stages."
        );
    }

    if (values.practices > 5) {
        throw new Error("Shared practices must be between 0 and 5.");
    }

    const automationScore = values.total === 0
        ? 0
        : (values.automated / values.total) * 100;

    const scores = {
        "Deployment frequency": Math.min(
            values.deployments / 20 * 100, 100
        ),

        "Lead time": Math.max(
            0, 100 * (1 - Math.min(values.leadTime / 168, 1))
        ),

        "Change failure rate": Math.max(
            0, 100 * (1 - Math.min(values.failureRate / 30, 1))
        ),

        "Recovery time": Math.max(
            0, 100 * (1 - Math.min(values.mttr / 72, 1))
        ),

        "Pipeline automation": automationScore,

        "Development-operations collaboration":
            values.practices / 5 * 100
    };

    const scoreValues = Object.values(scores);

    const overallScore = scoreValues.reduce(
        (sum, score) => sum + score, 0
    ) / scoreValues.length;

    let maturity;

    if (overallScore >= 85) {
        maturity = "Advanced";
    } else if (overallScore >= 70) {
        maturity = "Established";
    } else if (overallScore >= 50) {
        maturity = "Developing";
    } else {
        maturity = "Initial";
    }

    const recommendations = [];

    if (values.deployments < 5) {
        recommendations.push(
            "Increase deployment frequency through smaller releases."
        );
    }

    if (values.leadTime > 24) {
        recommendations.push(
            "Reduce lead time through continuous integration."
        );
    }

    if (values.failureRate > 15) {
        recommendations.push(
            "Improve automated testing and deployment validation."
        );
    }

    if (values.mttr > 24) {
        recommendations.push(
            "Introduce monitoring, alerting, and incident runbooks."
        );
    }

    if (automationScore < 80) {
        recommendations.push(
            "Automate additional pipeline stages."
        );
    }

    if (values.practices < 4) {
        recommendations.push(
            "Improve shared ownership and cross-team collaboration."
        );
    }

    if (recommendations.length === 0) {
        recommendations.push(
            "Maintain current practices and continuously improve."
        );
    }

    return {
        scores,
        overallScore,
        maturity,
        recommendations
    };
}

async function main() {
    const rl = readline.createInterface({
        input: process.stdin,
        output: process.stdout
    });

    const ask = (question) => new Promise((resolve) => {
        rl.question(question, resolve);
    });

    try {
        console.log("========================================");
        console.log("DEVOPS FUNDAMENTALS ASSESSMENT");
        console.log("========================================");

        const deployments = await ask("Deployments per week: ");
        const leadTime = await ask("Lead time (hours): ");
        const failureRate = await ask("Change failure rate (%): ");
        const mttr = await ask("Mean time to recovery (hours): ");
        const automated = await ask("Automated pipeline stages: ");
        const total = await ask("Total pipeline stages: ");
        const practices = await ask(
            "Shared DevOps practices (0-5): "
        );

        const result = assessDevOps(
            deployments,
            leadTime,
            failureRate,
            mttr,
            automated,
            total,
            practices
        );

        console.log("\nDEVOPS ASSESSMENT RESULTS");

        for (const [name, score] of Object.entries(result.scores)) {
            console.log(`${name}: ${score.toFixed(2)}/100`);
        }

        console.log(
            `\nOverall score: ${result.overallScore.toFixed(2)}/100`
        );

        console.log(`Maturity level: ${result.maturity}`);

        console.log("\nRECOMMENDATIONS");

        result.recommendations.forEach((item, index) => {
            console.log(`${index + 1}. ${item}`);
        });

    } catch (error) {
        console.error(`Input error: ${error.message}`);
        process.exitCode = 1;
    } finally {
        rl.close();
    }
}

if (require.main === module) {
    main();
}

module.exports = { assessDevOps };
