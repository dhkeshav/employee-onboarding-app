public with sharing class OnboardingService {

    // -------------------------
    // BACKGROUND CHECK TRIGGERS (called from LWC or Flow)
    // -------------------------

    /**
     * Enqueue a queueable job to run background check for a single employee.
     * This method is @AuraEnabled so LWC can call it imperatively.
     */
    @AuraEnabled
    public static void runBackgroundCheck(Id employeeId) {
        if (employeeId == null) return;
        System.enqueueJob(new BackgroundCheckQueueable(new List<Id>{ employeeId }));
    }

    /**
     * Enqueue a queueable job to run background checks for multiple employees.
     */
    @AuraEnabled
    public static void startBackgroundChecks(List<Id> employeeIds) {
        if (employeeIds == null || employeeIds.isEmpty()) return;
        System.enqueueJob(new BackgroundCheckQueueable(employeeIds));
    }

    // -------------------------
    // Nested Queueable - performs mock API callouts (uses Named Credential)
    // -------------------------
    public class BackgroundCheckQueueable implements Queueable, Database.AllowsCallouts {
        private List<Id> employeeIds;
        public BackgroundCheckQueueable(List<Id> employeeIds) {
            this.employeeIds = (employeeIds == null) ? new List<Id>() : employeeIds;
        }

        public void execute(QueueableContext ctx) {
            if (employeeIds.isEmpty()) return;

            List<Employee__c> employees = [
                SELECT Id, Name, Email__c
                FROM Employee__c
                WHERE Id IN :employeeIds
            ];

            Http http = new Http();
            List<Employee__c> updates = new List<Employee__c>();

            for (Employee__c e : employees) {
                try {
                    Integer rand = Math.abs(Crypto.getRandomInteger());
                    Integer randomTodoId = Math.mod(rand, 200) + 1;

                    HttpRequest req = new HttpRequest();
                    // JSONPlaceholder mock API path
                    req.setEndpoint('callout:BackgroundCheckProvider/todos/' + randomTodoId);
                    req.setMethod('GET');

                    HttpResponse res = http.send(req);
                    if (res.getStatusCode() == 200) {
                        Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
                        Boolean completed = (Boolean) body.get('completed');
                        String todoId = String.valueOf(body.get('id'));

                        Integer resultRand = Math.mod(Math.abs(Crypto.getRandomInteger()), 5);
                        String status;
                        if (resultRand == 0) status = 'Flagged';
                        else if (completed) status = 'Clear';
                        else status = 'Pending';

                        updates.add(new Employee__c(
                            Id = e.Id,
                            Background_Check_Status__c = status,
                            Background_Check_Id__c = 'BG-' + todoId
                        ));
                    } else {
                        updates.add(new Employee__c(Id = e.Id, Background_Check_Status__c = 'Error'));
                    }
                } catch (Exception ex) {
                    updates.add(new Employee__c(Id = e.Id, Background_Check_Status__c = 'Error'));
                }
            }

            if (!updates.isEmpty()) {
                try {
                    update updates;
                } catch (Exception ex) {
                    // In production, log to a custom object or monitoring system.
                }
            }
        }
    }
}