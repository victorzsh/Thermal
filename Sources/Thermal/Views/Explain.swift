import Foundation

/// Plain-language explanations shown as tooltips.
///
/// Every figure in this app is a term of art — "load average", "compressed
/// memory", "footprint" — and the number alone tells someone who does not
/// already know them nothing. They live together here so the same idea is
/// worded the same way wherever it appears, and so the wording can be reviewed
/// as prose rather than hunted for across views.
enum Explain {

    // MARK: - Processes

    static let process = """
        The program this row is about. Several rows can share a name: a browser \
        runs one process per tab, and a simulator boots hundreds under one device.
        """

    static let pid = """
        Process ID — the number macOS uses to refer to this process while it \
        runs. It is handed back out to a different program once this one exits, \
        so it identifies a process, never a program.
        """

    static let cpu = """
        Share of one CPU core being used right now, the same scale Activity \
        Monitor uses. 100% is one core fully busy, so a process spread over \
        several cores can read well above 100%.
        """

    static let memory = """
        Physical memory this process actually occupies — its footprint. Pages \
        it shares with other processes are not counted again here, which is why \
        adding up a simulator's processes gives a sane total.
        """

    static let threads = """
        How many threads the process is running. A high count is not itself a \
        problem: it usually means the program is built to do several things at \
        once, and idle threads cost nothing.
        """

    static let uptime = "How long ago this process started."

    static let command = """
        The full command the process was launched with. This is usually where \
        you recognise which project or tool a generic name like "node" or \
        "python3" belongs to.
        """

    static let terminate = """
        Asks the program to quit (SIGTERM), giving it the chance to save and \
        clean up. If it ignores the request, Thermal offers to force quit — it \
        never escalates on its own.
        """

    static let lockIcon = """
        Belongs to another user or to macOS itself. The kernel does not let \
        Thermal read its figures or signal it, so its CPU, memory and threads \
        show as "—" rather than as zero.
        """

    static let restricted = """
        Unknown, not zero: this process belongs to another user, and the kernel \
        refuses to report its figures to us.
        """

    static let search = """
        Matches against the process name, its full command, and its PID. Useful \
        for finding which of several "node" processes belongs to a project.
        """

    static let scopes = """
        Development — tools and servers Thermal recognises (node, postgres, \
        vite, cargo and the like).
        Simulators — processes running inside a booted iOS simulator, plus the \
        host services that run them.
        My Processes — everything running under your user account.
        All — every process on the Mac, including the system's own.
        """

    static let noSearchMatch = """
        No process in this group matches your search. Try a shorter term, or \
        widen the group.
        """

    static let matchCount = "How many processes match the current group and search."

    // MARK: - Overview

    static let cpuMeter = """
        How much of the machine's total CPU capacity is in use, across every \
        core. The line behind it is the last 90 samples, oldest on the left.
        """

    static let memoryMeter = """
        Memory in use, excluding the file cache macOS can reclaim at any time. \
        This is the same "Memory Used" figure Activity Monitor reports.
        """

    static let diskMeter = """
        How full the boot volume is. On an Apple Silicon Mac the system and \
        data volumes share one container, so this covers the whole disk.
        """

    static func load(cores: Int) -> String {
        let scale =
            cores > 0
            ? "This Mac has \(cores) cores, so around \(cores) means fully busy and much higher means work is queueing up."
            : "Compare it against the number of cores the machine has."
        return """
            Load average: the average number of processes either running or \
            waiting for their turn on a CPU, over the last minute. \(scale)
            """
    }

    static let compressed = """
        Memory macOS squeezed down to make room, instead of writing it out to \
        disk. Some compression is normal and healthy — it is much cheaper than \
        swapping. A large figure that keeps climbing means the machine is short \
        on RAM.
        """

    static let cache = """
        File cache: memory holding recently read files. It counts as free — \
        macOS hands it back the moment something needs it.
        """

    static let swap = """
        Memory that had to be written out to disk because RAM ran out. Disk is \
        orders of magnitude slower than RAM, so a large and growing figure is \
        the usual explanation for a Mac that feels sluggish.
        """

    static let diskFree = """
        Space you can still write to. It excludes the blocks macOS reserves for \
        root, which are not yours to spend — counting them would overstate what \
        is left by several gigabytes.
        """

    static let listeningPorts = """
        Programs waiting for network connections: dev servers, databases, and \
        macOS's own services. The ones on localhost can only be reached from \
        this Mac; the rest are reachable from your network.
        """

    // MARK: - Insights

    static let topCPU = """
        Which apps are working the CPU at this instant, heaviest first. An app's \
        processes are added up together, so a browser's tabs and an editor's \
        helpers count as one entry rather than filling the list.
        """

    static let topMemory = """
        Which apps are holding the most physical memory right now. Pages an \
        app shares with others are counted once, so the figures add up rather \
        than double-counting a shared runtime.
        """

    static let topCPUTime = """
        Total CPU time each app has burned through since it started — the \
        cumulative work, not the current rate. An app that quietly used 5% for \
        eight hours outranks one that spiked to 100% for a minute, which is \
        what you want when hunting down what drained the battery.
        """

    static let cpuTimeCaveat = """
        CPU time is counted per process, and the kernel stops counting when a \
        process exits — so this covers what is running now, not everything that \
        has run since the Mac booted.
        """

    static let freeUpMemory = """
        Runs /usr/sbin/purge, the system's own tool for handing cached and \
        compressed pages back to the free pool. Nothing is quit and no running \
        app is interrupted — the only cost is that reads being served from the \
        cache go back to the disk for a while. It needs administrator rights, \
        so macOS will ask for your password.
        """

    static let freeUpCPU = """
        There is no system call that hands CPU back the way "Free Up Memory" \
        hands back cached pages: a core is only free once something stops asking \
        for it. So this does the one thing that actually works — it asks the \
        heaviest apps to quit, by the same route as the Quit menu item, giving \
        them the chance to prompt about unsaved work. Nothing is ever force \
        quit, and Thermal never picks without showing you the list first.

        Only apps and dev servers are offered. A macOS background service is         restarted by the system within seconds of being closed, so listing one         here would be suggesting something that cannot work.
        """

    static let uptimeCard = """
        How long since this Mac last booted, sleep included — the same figure \
        the `uptime` command reports. Restarting is what resets it; closing the \
        lid is not.
        """

    static let batteryCard = """
        Cycles count full charges, not pluggings-in: two half discharges make \
        one cycle. Health is what a full charge holds today against what it \
        held when new, which is the "Maximum Capacity" figure in System \
        Settings. Both come straight from the battery's own controller.
        """

    // MARK: - Temperature

    static let temperature = """
        How hot the CPU's silicon is, averaged over the temperature sensors \
        built into it — one per core on Apple Silicon. It is read from the same \
        controller the fans are driven from, so it is the machine's own figure, \
        not an estimate from how busy the CPU is.

        Heat is not damage: the chip is designed for this and protects itself by \
        slowing down long before anything is at risk. What a high reading costs \
        you is speed and fan noise.
        """

    static let temperatureScale = """
        Where this reading sits between idling and the point macOS starts \
        holding the chip back. The bands are set against the average across the \
        cores, so an individual core will read 10-15 °C above it under load \
        without meaning anything is wrong.
        """

    static let temperatureHistory = """
        The last readings, oldest on the left. The shape matters more than the \
        number: a line that climbs and settles is the cooling doing its job, \
        while one that keeps climbing is heat going in faster than it comes out.
        """

    static let hottestCore = """
        The hottest single sensor on the die. Throttling follows this rather \
        than the average, so it is the figure that decides when the machine \
        slows down.
        """

    static let macOSThermalState = """
        macOS's own verdict, which is a different thing from the temperature: \
        it is the state the system acts on. Nominal and Fair are business as \
        usual; at Serious and Critical it is actively slowing the chip down and \
        deferring background work.
        """

    static let noSensors = """
        This Mac exposes no temperature sensor Thermal recognises. Every Mac \
        from the last decade does, so this most likely means a model whose \
        sensor names are new.
        """

    static let devProcesses = """
        Development tools and servers Thermal recognises by their name or by \
        the command they were started with, heaviest first.
        """
}
