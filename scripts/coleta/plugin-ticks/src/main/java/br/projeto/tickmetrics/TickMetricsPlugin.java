package br.projeto.tickmetrics;

import com.destroystokyo.paper.event.server.ServerTickEndEvent;
import org.bukkit.event.EventHandler;
import org.bukkit.event.Listener;
import org.bukkit.plugin.java.JavaPlugin;

import java.io.BufferedWriter;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardOpenOption;
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;

public final class TickMetricsPlugin extends JavaPlugin implements Listener {

    private BufferedWriter writer;
    private String runId;
    private long recordedTicks = 0;

    private static final DateTimeFormatter FILE_TIME =
            DateTimeFormatter.ofPattern("yyyyMMdd'T'HHmmss'Z'")
                    .withZone(ZoneOffset.UTC);

    @Override
    public void onEnable() {
        runId = FILE_TIME.format(Instant.now());

        try {
            Path directory = Paths.get("/data/tick-metrics");
            Files.createDirectories(directory);

            Path file = directory.resolve("ticks-" + runId + ".csv");

            writer = Files.newBufferedWriter(
                    file,
                    StandardCharsets.UTF_8,
                    StandardOpenOption.CREATE_NEW,
                    StandardOpenOption.WRITE
            );

            writer.write(
                    "timestamp_utc,run_id,tick_number,tick_duration_ms,time_remaining_ms"
            );
            writer.newLine();
            writer.flush();

            getServer().getPluginManager().registerEvents(this, this);

            getLogger().info("Coleta de ticks iniciada: " + file);
        } catch (IOException e) {
            getLogger().severe("Não foi possível abrir o CSV de ticks: " + e);
            getServer().getPluginManager().disablePlugin(this);
        }
    }

    @EventHandler
    public void onTickEnd(ServerTickEndEvent event) {
        if (writer == null) {
            return;
        }

        try {
            String timestamp = Instant.now().toString();

            writer.write(timestamp);
            writer.write(",");
            writer.write(runId);
            writer.write(",");
            writer.write(Integer.toString(event.getTickNumber()));
            writer.write(",");
            writer.write(Double.toString(event.getTickDuration()));
            writer.write(",");
            writer.write(Double.toString(event.getTimeRemaining() / 1_000_000.0));
            writer.newLine();

            recordedTicks++;

            // Flush a cada 20 ticks para limitar a perda de dados
            // sem forçar uma gravação em disco em todos os ticks.
            if (recordedTicks % 20 == 0) {
                writer.flush();
            }
        } catch (IOException e) {
            getLogger().severe("Erro ao gravar duração de tick: " + e);
        }
    }

    @Override
    public void onDisable() {
        if (writer != null) {
            try {
                writer.flush();
                writer.close();
                getLogger().info(
                        "Coleta encerrada. Registros gravados: " + recordedTicks
                );
            } catch (IOException e) {
                getLogger().severe("Erro ao fechar CSV de ticks: " + e);
            }
        }
    }
}
