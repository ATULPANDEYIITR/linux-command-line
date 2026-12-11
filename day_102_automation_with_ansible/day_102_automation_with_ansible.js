"use strict";

/*
 * Ansible Automation Workflow Planner
 *
 * Demonstrates:
 * - Structured inventory and group inheritance
 * - Playbook and role composition
 * - Variable precedence
 * - Task dependency evaluation
 * - Asynchronous execution
 * - Idempotent state reconciliation
 * - Handlers and notifications
 * - Check mode
 * - Execution events and audit records
 *
 * Runtime: Node.js 18+
 * Dependencies: Node.js standard library only
 */

const fs = require("node:fs/promises");
const path = require("node:path");
const { EventEmitter } = require("node:events");
const crypto = require("node:crypto");

class AutomationError extends Error {}
class ValidationError extends AutomationError {}
class ExecutionError extends AutomationError {}

const TaskStatus = Object.freeze({
    OK: "ok",
    CHANGED: "changed",
    FAILED: "failed",
    SKIPPED: "skipped"
});

function validateName(value, field) {
    if (
        typeof value !== "string" ||
        !/^[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}$/.test(value)
    ) {
        throw new ValidationError(`Invalid ${field}`);
    }
}

function clone(value) {
    return structuredClone(value);
}

class Inventory {
    #hosts = new Map();
    #groups = new Map();

    addGroup(name, variables = {}) {
        validateName(name, "group name");

        if (this.#groups.has(name)) {
            throw new ValidationError(`Duplicate group: ${name}`);
        }

        this.#groups.set(name, {
            variables: clone(variables),
            hosts: new Set()
        });
    }

    addHost(host) {
        validateName(host.name, "hostname");

        if (this.#hosts.has(host.name)) {
            throw new ValidationError(`Duplicate host: ${host.name}`);
        }

        if (!Array.isArray(host.groups) || !host.groups.length) {
            throw new ValidationError("A host must belong to a group");
        }

        const normalized = {
            name: host.name,
            address: host.address,
            groups: new Set(host.groups),
            variables: clone(host.variables || {}),
            state: clone(host.state || {}),
            reachable: host.reachable !== false
        };

        for (const group of normalized.groups) {
            if (!this.#groups.has(group)) {
                throw new ValidationError(`Unknown group: ${group}`);
            }
        }

        this.#hosts.set(host.name, normalized);

        for (const group of normalized.groups) {
            this.#groups.get(group).hosts.add(host.name);
        }
    }

    select(pattern) {
        if (pattern === "all") {
            return [...this.#hosts.values()];
        }

        const group = this.#groups.get(pattern);

        if (group) {
            return [...group.hosts].map(name => this.#hosts.get(name));
        }

        const host = this.#hosts.get(pattern);
        return host ? [host] : [];
    }

    resolveVariables(host, playVariables = {}, extraVariables = {}) {
        const result = {};

        // Lower-precedence group values are applied first.
        for (const groupName of [...host.groups].sort()) {
            Object.assign(
                result,
                this.#groups.get(groupName).variables
            );
        }

        // Host variables override group variables.
        Object.assign(result, host.variables);

        // Play variables and explicit extra variables have higher precedence.
        Object.assign(result, playVariables);
        Object.assign(result, extraVariables);

        return Object.freeze(result);
    }

    get hosts() {
        return [...this.#hosts.values()];
    }
}

class AutomationTask {
    constructor({
        name,
        module,
        args = {},
        tags = [],
        notify = [],
        condition = () => true,
        dependencies = []
    }) {
        if (!name || typeof name !== "string") {
            throw new ValidationError("Task name is required");
        }

        this.name = name;
        this.module = module;
        this.args = clone(args);
        this.tags = new Set(tags);
        this.notify = [...notify];
        this.condition = condition;
        this.dependencies = [...dependencies];
    }
}

class Role {
    constructor(name, defaults, tasks, handlers = []) {
        validateName(name, "role name");
        this.name = name;
        this.defaults = Object.freeze(clone(defaults));
        this.tasks = tasks;
        this.handlers = handlers;
    }
}

class Playbook {
    constructor({
        name,
        hosts,
        variables = {},
        roles = [],
        tasks = [],
        handlers = [],
        serial = 0
    }) {
        this.name = name;
        this.hosts = hosts;
        this.variables = clone(variables);
        this.roles = roles;
        this.tasks = tasks;
        this.handlers = new Map(
            handlers.map(handler => [handler.name, handler])
        );
        this.serial = serial;
    }

    compile() {
        const tasks = [];

        for (const role of this.roles) {
            tasks.push(...role.tasks);
        }

        tasks.push(...this.tasks);

        const taskNames = new Set();

        for (const task of tasks) {
            if (taskNames.has(task.name)) {
                throw new ValidationError(
                    `Duplicate task name: ${task.name}`
                );
            }

            taskNames.add(task.name);

            for (const dependency of task.dependencies) {
                if (!taskNames.has(dependency)) {
                    throw new ValidationError(
                        `Dependency must precede task: ${dependency}`
                    );
                }
            }

            for (const handlerName of task.notify) {
                if (!this.handlers.has(handlerName)) {
                    throw new ValidationError(
                        `Unknown handler: ${handlerName}`
                    );
                }
            }
        }

        return tasks;
    }
}

class ExecutionEngine extends EventEmitter {
    constructor(inventory, {
        checkMode = false,
        tags = [],
        concurrency = 2,
        extraVariables = {}
    } = {}) {
        super();

        if (!Number.isInteger(concurrency) || concurrency < 1) {
            throw new ValidationError("Concurrency must be positive");
        }

        this.inventory = inventory;
        this.checkMode = checkMode;
        this.tags = new Set(tags);
        this.concurrency = concurrency;
        this.extraVariables = clone(extraVariables);
        this.audit = [];
        this.pendingHandlers = new Map();
        this.runId = crypto.randomUUID();
    }

    record(host, task, status, message) {
        const entry = Object.freeze({
            runId: this.runId,
            timestamp: new Date().toISOString(),
            host: host.name,
            task: task.name,
            status,
            message
        });

        this.audit.push(entry);
        this.emit("task", entry);
        return entry;
    }

    async executeModule(host, task, variables) {
        const { module, args } = task;

        switch (module) {
            case "package": {
                const { name, state = "present" } = args;

                if (!name || !["present", "absent"].includes(state)) {
                    throw new ValidationError("Invalid package arguments");
                }

                const packages = host.state.packages ||= [];
                const exists = packages.includes(name);
                const desired = state === "present";

                if (exists === desired) {
                    return [TaskStatus.OK, "Package already configured"];
                }

                if (!this.checkMode) {
                    if (desired) packages.push(name);
                    else packages.splice(packages.indexOf(name), 1);
                }

                return [TaskStatus.CHANGED, `Package ${name}: ${state}`];
            }

            case "service": {
                const { name, state = "started", enabled = true } = args;

                if (
                    !name ||
                    !["started", "stopped", "restarted"].includes(state) ||
                    typeof enabled !== "boolean"
                ) {
                    throw new ValidationError("Invalid service arguments");
                }

                const services = host.state.services ||= {};
                const current = services[name] || {
                    state: "stopped",
                    enabled: false
                };

                const desiredState =
                    state === "restarted" ? "started" : state;

                const changed =
                    current.state !== desiredState ||
                    current.enabled !== enabled ||
                    state === "restarted";

                if (!changed) {
                    return [TaskStatus.OK, "Service already configured"];
                }

                if (!this.checkMode) {
                    services[name] = {
                        state: desiredState,
                        enabled
                    };
                }

                return [TaskStatus.CHANGED, `Service ${name} updated`];
            }

            case "template": {
                const { destination, content } = args;

                if (
                    typeof destination !== "string" ||
                    !destination.startsWith("/") ||
                    typeof content !== "string"
                ) {
                    throw new ValidationError("Invalid template arguments");
                }

                const rendered = content.replace(
                    /{{\s*([a-zA-Z_][a-zA-Z0-9_]*)\s*}}/g,
                    (_, key) => {
                        if (!Object.hasOwn(variables, key)) {
                            throw new ValidationError(
                                `Undefined variable: ${key}`
                            );
                        }

                        const value = variables[key];

                        if (
                            value !== null &&
                            typeof value === "object"
                        ) {
                            throw new ValidationError(
                                `Invalid template value: ${key}`
                            );
                        }

                        return String(value);
                    }
                );

                const files = host.state.files ||= {};

                if (files[destination] === rendered) {
                    return [TaskStatus.OK, "Template unchanged"];
                }

                if (!this.checkMode) {
                    files[destination] = rendered;
                }

                return [TaskStatus.CHANGED, "Template rendered"];
            }

            case "assert": {
                const { variable, expected } = args;

                if (!Object.hasOwn(variables, variable)) {
                    throw new ValidationError(
                        `Missing variable: ${variable}`
                    );
                }

                if (variables[variable] !== expected) {
                    throw new ExecutionError(
                        `Assertion failed for ${variable}`
                    );
                }

                return [TaskStatus.OK, "Assertion passed"];
            }

            case "command": {
                const { command, creates } = args;

                if (
                    typeof command !== "string" ||
                    !command.trim() ||
                    typeof creates !== "string" ||
                    !creates.startsWith("/")
                ) {
                    throw new ValidationError(
                        "Command requires a nonempty command and absolute creates path"
                    );
                }

                if (host.state.files?.[creates] !== undefined) {
                    return [TaskStatus.OK, "Command guard satisfied"];
                }

                if (!this.checkMode) {
                    const log = host.state.commandLog ||= [];
                    log.push(command);
                }

                return [TaskStatus.CHANGED, "Command scheduled"];
            }

            default:
                throw new ValidationError(`Unsupported module: ${module}`);
        }
    }

    async runTask(host, task, variables, completed) {
        if (this.tags.size &&
            ![...task.tags].some(tag =>
                this.tags.has(tag) || tag === "always"
            )) {
            return this.record(
                host, task, TaskStatus.SKIPPED, "Tag not selected"
            );
        }

        if (!task.dependencies.every(name => completed.has(name))) {
            return this.record(
                host, task, TaskStatus.SKIPPED, "Dependency not completed"
            );
        }

        if (!task.condition(host, variables)) {
            return this.record(
                host, task, TaskStatus.SKIPPED, "Condition not satisfied"
            );
        }

        if (!host.reachable) {
            return this.record(
                host, task, TaskStatus.FAILED, "Host unreachable"
            );
        }

        try {
            // Asynchronous scheduling allows independent hosts to run concurrently.
            await new Promise(resolve => setImmediate(resolve));

            const [status, message] = await this.executeModule(
                host, task, variables
            );

            const result = this.record(host, task, status, message);

            if (status === TaskStatus.CHANGED) {
                for (const name of task.notify) {
                    if (!this.pendingHandlers.has(host.name)) {
                        this.pendingHandlers.set(host.name, new Set());
                    }

                    this.pendingHandlers.get(host.name).add(name);
                }
            }

            if (status !== TaskStatus.FAILED) {
                completed.add(task.name);
            }

            return result;

        } catch (error) {
            return this.record(
                host,
                task,
                TaskStatus.FAILED,
                error.message
            );
        }
    }

    async runHandlers(host, playbook) {
        const pending = this.pendingHandlers.get(host.name) || new Set();

        for (const name of pending) {
            const handler = playbook.handlers.get(name);

            if (!handler) {
                this.record(
                    host,
                    { name },
                    TaskStatus.FAILED,
                    "Handler missing"
                );
                continue;
            }

            await this.runTask(
                host,
                handler,
                this.inventory.resolveVariables(host, playbook.variables),
                new Set()
            );
        }

        this.pendingHandlers.delete(host.name);
    }

    async runPlaybook(playbook) {
        const tasks = playbook.compile();
        const selected = playbook.hosts.flatMap(pattern =>
            this.inventory.select(pattern)
        );

        const uniqueHosts = [
            ...new Map(selected.map(host => [host.name, host])).values()
        ];

        if (!uniqueHosts.length) {
            throw new ValidationError("Playbook selected no hosts");
        }

        const batchSize = playbook.serial || uniqueHosts.length;

        for (let offset = 0; offset < uniqueHosts.length; offset += batchSize) {
            const batch = uniqueHosts.slice(offset, offset + batchSize);

            // Process hosts in bounded concurrent batches.
            for (let i = 0; i < batch.length; i += this.concurrency) {
                const concurrentHosts = batch.slice(i, i + this.concurrency);

                await Promise.all(concurrentHosts.map(async host => {
                    const roleDefaults = Object.assign(
                        {},
                        ...playbook.roles.map(role => role.defaults)
                    );

                    const variables = this.inventory.resolveVariables(
                        host,
                        {
                            ...roleDefaults,
                            ...playbook.variables
                        },
                        this.extraVariables
                    );

                    const completed = new Set();

                    for (const task of tasks) {
                        const result = await this.runTask(
                            host, task, variables, completed
                        );

                        if (result.status === TaskStatus.FAILED) {
                            return;
                        }
                    }

                    await this.runHandlers(host, playbook);
                }));
            }
        }

        return this.report();
    }

    report() {
        const summary = {};

        for (const entry of this.audit) {
            summary[entry.host] ||= {
                ok: 0,
                changed: 0,
                failed: 0,
                skipped: 0
            };

            summary[entry.host][entry.status]++;
        }

        return {
            runId: this.runId,
            checkMode: this.checkMode,
            summary,
            events: [...this.audit]
        };
    }
}

function createExample() {
    const inventory = new Inventory();

    inventory.addGroup("webservers", {
        environment: "production",
        http_port: 8080
    });

    inventory.addGroup("databases", {
        database_port: 5432
    });

    inventory.addHost({
        name: "web01",
        address: "192.0.2.10",
        groups: ["webservers"],
        variables: { server_name: "web01.internal" }
    });

    inventory.addHost({
        name: "web02",
        address: "192.0.2.11",
        groups: ["webservers"],
        variables: { server_name: "web02.internal" }
    });

    inventory.addHost({
        name: "db01",
        address: "192.0.2.20",
        groups: ["databases"]
    });

    const restartNginx = new AutomationTask({
        name: "Restart Nginx",
        module: "service",
        args: {
            name: "nginx",
            state: "restarted",
            enabled: true
        }
    });

    const webRole = new Role(
        "webserver",
        { application_name: "inventory-api" },
        [
            new AutomationTask({
                name: "Install Nginx",
                module: "package",
                args: { name: "nginx", state: "present" },
                tags: ["packages"]
            }),
            new AutomationTask({
                name: "Configure virtual host",
                module: "template",
                args: {
                    destination: "/etc/nginx/conf.d/app.conf",
                    content:
                        "server_name {{ server_name }};\n" +
                        "listen {{ http_port }};\n" +
                        "application {{ application_name }};\n"
                },
                tags: ["configuration"],
                notify: ["Restart Nginx"],
                dependencies: ["Install Nginx"]
            })
        ],
        [restartNginx]
    );

    const playbook = new Playbook({
        name: "Deploy production web infrastructure",
        hosts: ["webservers"],
        variables: {
            http_port: 8080,
            application_name: "inventory-api"
        },
        roles: [webRole],
        handlers: [restartNginx],
        serial: 2
    });

    return { inventory, playbook };
}

async function main() {
    const args = new Set(process.argv.slice(2));
    const checkMode = args.has("--check");

    const { inventory, playbook } = createExample();

    const engine = new ExecutionEngine(inventory, {
        checkMode,
        concurrency: 2,
        tags: args.has("--packages") ? ["packages"] : []
    });

    engine.on("task", event => {
        console.log(
            `${event.host.padEnd(8)} ${event.status.padEnd(7)} ` +
            `${event.task}: ${event.message}`
        );
    });

    try {
        const report = await engine.runPlaybook(playbook);

        const outputPath = path.resolve("ansible-js-report.json");

        await fs.writeFile(
            outputPath,
            JSON.stringify(report, null, 2),
            { encoding: "utf8", mode: 0o600 }
        );

        console.log("\nExecution summary:");
        console.log(JSON.stringify(report.summary, null, 2));

        if (Object.values(report.summary).some(item => item.failed > 0)) {
            process.exitCode = 1;
        }

    } catch (error) {
        console.error(`Automation failed: ${error.message}`);
        process.exitCode = 2;
    }
}

if (require.main === module) {
    main().catch(error => {
        console.error(error);
        process.exitCode = 2;
    });
}

module.exports = {
    Inventory,
    AutomationTask,
    Role,
    Playbook,
    ExecutionEngine,
    createExample
};
