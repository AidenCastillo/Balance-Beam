#include <ESP32Servo.h>

// --- Pin Definitions ---
const int PIN_TRIG  = 12;  
const int PIN_ECHO  = 14;  
const int PIN_SERVO = 13;  

// --- System Boundaries (Dynamically updated by calibration) ---
float MIN_DIST_CM = 2.0;    // Fallback default
float MAX_DIST_CM = 57.0;   // Fallback default

// --- PID Coefficients (Tune these during testing) ---
float Kp = 2.5;  
float Ki = 0.1;  
float Kd = 0.8;  

// --- PID Variables ---
float setpoint = 29.5; 
float error, lastError;
float integral, derivative;
float pidOutput;

// --- Timing Variables ---
unsigned long lastTime = 0;
const unsigned long SAMPLE_TIME_MS = 20; 

Servo balanceServo;

// Function to read HC-SR04 Ultrasonic Distance in cm
float readDistance() {
  digitalWrite(PIN_TRIG, LOW);
  delayMicroseconds(2);
  
  digitalWrite(PIN_TRIG, HIGH);
  delayMicroseconds(10);
  digitalWrite(PIN_TRIG, LOW);
  
  long duration = pulseIn(PIN_ECHO, HIGH, 30000); // 30ms timeout 
  float distance = (duration * 0.0343) / 2.0;
  
  return distance;
}

// Reusable function to sample the sensor multiple times for noise rejection
float getFilteredDistance() {
  float sum = 0;
  int validSamples = 0;
  for (int i = 0; i < 10; i++) {
    float d = readDistance();
    if (d > 1.0 && d < 150.0) { // Discard clear sonic anomalies
      sum += d;
      validSamples++;
    }
    delay(15);
  }
  return (validSamples > 0) ? (sum / validSamples) : -1.0;
}

// Auto-Calibration Sequence executed at startup
void runAutoCalibration() {
  Serial.println("=== STARTING AUTO-CALIBRATION ===");
  Serial.println("Ensure the ball is free to roll on the beam.");
  
  // 1. Tilt beam downward toward the sensor
  Serial.println("Tilting to find MIN distance (ball near sensor)...");
  balanceServo.write(45); // Adjust angle depending on your mechanical linkage orientation
  delay(2500);            // Wait for ball to roll and settle completely
  
  float measuredMin = getFilteredDistance();
  if (measuredMin > 0) {
    MIN_DIST_CM = measuredMin + 1.0; // Add 1cm safety offset from the sensor face
  }
  
  // 2. Tilt beam upward away from the sensor
  Serial.println("Tilting to find MAX distance (ball at far end)...");
  balanceServo.write(135); // Opposite tilt angle 
  delay(2500);             // Wait for ball to roll and settle completely
  
  float measuredMax = getFilteredDistance();
  if (measuredMax > 0) {
    MAX_DIST_CM = measuredMax - 1.0; // Subtract 1cm safety offset from the far end wall
  }
  
  // 3. Calculate Center Setpoint and return to level horizontal stance
  setpoint = MIN_DIST_CM + ((MAX_DIST_CM - MIN_DIST_CM) / 2.0);
  balanceServo.write(90);  // Reset to level flat horizontal position
  delay(1000);             // Let system stabilize
  
  Serial.println("=== CALIBRATION COMPLETE ===");
  Serial.print("Detected MIN: "); Serial.print(MIN_DIST_CM); Serial.println(" cm");
  Serial.print("Detected MAX: "); Serial.print(MAX_DIST_CM); Serial.println(" cm");
  Serial.print("Calculated Center Setpoint: "); Serial.print(setpoint); Serial.println(" cm");
  Serial.println("Starting PID balancing loop in 3 seconds...");
  delay(3000);
}

void setup() {
  Serial.begin(115200);
  
  pinMode(PIN_TRIG, OUTPUT);
  pinMode(PIN_ECHO, INPUT);
  
  ESP32PWM::allocateTimer(0);
  balanceServo.setPeriodHertz(50); 
  balanceServo.attach(PIN_SERVO, 1000, 2000); 
  
  // Execute calibration prior to turning on the PID processing engine
  runAutoCalibration();
  
  lastTime = millis();
}

void loop() {
  unsigned long currentTime = millis();
  unsigned long elapsedTime = currentTime - lastTime;
  
  if (elapsedTime >= SAMPLE_TIME_MS) {
    float currentDistance = readDistance();
    
    // Dynamically constrain using the newly learned structural bounds
    if (currentDistance >= MIN_DIST_CM && currentDistance <= MAX_DIST_CM) {
      
      error = setpoint - currentDistance;
      
      integral += error * (elapsedTime / 1000.0);
      integral = constrain(integral, -50, 50); 
      
      derivative = (error - lastError) / (elapsedTime / 1000.0);
      
      pidOutput = (Kp * error) + (Ki * integral) + (Kd * derivative);
      
      float servoAngle = 90.0 + pidOutput;
      servoAngle = constrain(servoAngle, 45.0, 135.0); // Keep operations within safe tilt ranges
      
      balanceServo.write(servoAngle);
      
      lastError = error;
      lastTime = currentTime;
      
      Serial.print("Target:"); Serial.print(setpoint); Serial.print(",");
      Serial.print("Distance:"); Serial.print(currentDistance); Serial.print(",");
      Serial.print("Servo_Angle:"); Serial.println(servoAngle);
    }
  }
}
