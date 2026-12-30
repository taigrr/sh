package interp_test

import (
	"bytes"
	"context"
	"os"
	"runtime"
	"strings"
	"testing"
	"time"

	"mvdan.cc/sh/v3/interp"
	"mvdan.cc/sh/v3/syntax"
)

func tlaSkip(t *testing.T, id string) {
	if os.Getenv("TLA_REPRO") == "" {
		t.Skip("TLA finding " + id + ": not fixed")
	}
}

// SH-1: Run returns while a background job still writes to the Stdout writer,
// so a caller reading a bytes.Buffer after Run races with the job (-race).
func TestTLAFindingSH1(t *testing.T) {
	tlaSkip(t, "SH-1")
	var out bytes.Buffer
	file, err := syntax.NewParser().Parse(strings.NewReader("{ sleep 0.05; echo late; } &"), "")
	if err != nil {
		t.Fatal(err)
	}
	r, _ := interp.New(interp.StdIO(nil, &out, &out))
	if err := r.Run(context.Background(), file); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) && out.Len() == 0 {
		_ = out.String()
	}
	r.WaitBackground()
	if out.Len() != 0 {
		t.Fatalf("job wrote %q after Run returned", out.String())
	}
}

// SH-2: with a non-*os.File stdin larger than a pipe buffer, a command that
// never reads stdin leaves the newStdinFile copy goroutine blocked forever.
func TestTLAFindingSH2(t *testing.T) {
	tlaSkip(t, "SH-2")
	before := runtime.NumGoroutine()
	payload := bytes.Repeat([]byte("x"), 1<<20)
	file, _ := syntax.NewParser().Parse(strings.NewReader("true"), "")
	r, _ := interp.New(interp.StdIO(bytes.NewReader(payload), nil, nil))
	if err := r.Run(context.Background(), file); err != nil {
		t.Fatal(err)
	}
	r.WaitBackground()
	time.Sleep(200 * time.Millisecond)
	if after := runtime.NumGoroutine(); after > before {
		t.Fatalf("%d goroutines leaked after Run and WaitBackground", after-before)
	}
}
