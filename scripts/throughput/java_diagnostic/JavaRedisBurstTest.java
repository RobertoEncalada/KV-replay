import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

public final class JavaRedisBurstTest {
  private static final byte[] PING =
      "*1\r\n$4\r\nPING\r\n".getBytes(StandardCharsets.US_ASCII);

  private static void readFully(InputStream input, byte[] buffer)
      throws Exception {
    int position = 0;

    while (position < buffer.length) {
      int read = input.read(buffer, position, buffer.length - position);

      if (read < 0) {
        throw new IllegalStateException(
            "La conexión terminó antes de recibir PONG."
        );
      }

      position += read;
    }
  }

  private static String errorKey(Throwable throwable) {
    Throwable cause = throwable;

    while (cause.getCause() != null) {
      cause = cause.getCause();
    }

    return cause.getClass().getName() + ": " + cause.getMessage();
  }

  public static void main(String[] args) throws Exception {
    int clients = args.length > 0
        ? Integer.parseInt(args[0])
        : 250;

    int operationsPerClient = args.length > 1
        ? Integer.parseInt(args[1])
        : 4000;

    String host = args.length > 2
        ? args[2]
        : "127.0.0.1";

    int port = args.length > 3
        ? Integer.parseInt(args[3])
        : 6379;

    int timeoutMs = 10_000;

    ExecutorService executor =
        Executors.newFixedThreadPool(clients);

    CountDownLatch ready = new CountDownLatch(clients);
    CountDownLatch start = new CountDownLatch(1);

    AtomicInteger connected = new AtomicInteger();
    AtomicInteger completedClients = new AtomicInteger();
    AtomicLong completedOperations = new AtomicLong();

    Map<String, AtomicInteger> errors =
        new ConcurrentHashMap<>();

    for (int clientId = 0; clientId < clients; clientId++) {
      executor.submit(() -> {
        ready.countDown();

        try {
          start.await();

          try (Socket socket = new Socket()) {
            socket.connect(
                new InetSocketAddress(host, port),
                timeoutMs
            );

            socket.setSoTimeout(timeoutMs);
            socket.setTcpNoDelay(true);

            connected.incrementAndGet();

            OutputStream output = socket.getOutputStream();
            InputStream input = socket.getInputStream();

            byte[] response = new byte[7];

            for (int operation = 0;
                 operation < operationsPerClient;
                 operation++) {

              output.write(PING);
              readFully(input, response);

              String reply = new String(
                  response,
                  StandardCharsets.US_ASCII
              );

              if (!"+PONG\r\n".equals(reply)) {
                throw new IllegalStateException(
                    "Respuesta inesperada: " + reply
                );
              }

              completedOperations.incrementAndGet();
            }

            completedClients.incrementAndGet();
          }
        } catch (Throwable throwable) {
          errors.computeIfAbsent(
              errorKey(throwable),
              ignored -> new AtomicInteger()
          ).incrementAndGet();
        }
      });
    }

    if (!ready.await(30, TimeUnit.SECONDS)) {
      throw new IllegalStateException(
          "No todos los workers estuvieron listos."
      );
    }

    long started = System.nanoTime();
    start.countDown();

    executor.shutdown();

    if (!executor.awaitTermination(10, TimeUnit.MINUTES)) {
      executor.shutdownNow();
      throw new IllegalStateException(
          "La prueba excedió el tiempo máximo."
      );
    }

    double seconds =
        (System.nanoTime() - started) / 1_000_000_000.0;

    System.out.println("requested_clients=" + clients);
    System.out.println(
        "operations_per_client=" + operationsPerClient
    );
    System.out.println(
        "connected_clients=" + connected.get()
    );
    System.out.println(
        "completed_clients=" + completedClients.get()
    );
    System.out.println(
        "completed_operations=" + completedOperations.get()
    );
    System.out.printf("runtime_seconds=%.3f%n", seconds);
    System.out.printf(
        "throughput_ops_sec=%.2f%n",
        completedOperations.get() / seconds
    );
    System.out.println("error_groups=" + errors.size());

    for (Map.Entry<String, AtomicInteger> entry
        : errors.entrySet()) {
      System.out.println(
          "error=" + entry.getValue().get()
              + " | " + entry.getKey()
      );
    }

    if (completedClients.get() != clients) {
      System.exit(1);
    }
  }
}
