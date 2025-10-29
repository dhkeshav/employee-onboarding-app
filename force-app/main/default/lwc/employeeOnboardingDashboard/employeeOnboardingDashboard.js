import { LightningElement, track, wire } from 'lwc';
import getEmployeeData from '@salesforce/apex/EmployeeDashboardController.getEmployeeData';
import getSummaryData from '@salesforce/apex/EmployeeDashboardController.getSummaryData';
import runBackgroundCheck from '@salesforce/apex/OnboardingService.runBackgroundCheck';
import createEmployeeApex from '@salesforce/apex/EmployeeDashboardController.createEmployee';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { refreshApex } from '@salesforce/apex';

export default class EmployeeOnboardingDashboard extends LightningElement {
    @track employees = [];
    @track summary;
    searchKey = '';
    filterStatus = 'All';

    wiredEmployeesResult;
    wiredSummaryResult;

    // Create modal state & data
    showCreateModal = false;
    @track newEmployee = {
        name: '',
        employeeNumber: '',
        email: '',
        phone: '',
        jobTitle: '',
        managerId: '',
        startDate: ''
    };

    get statusOptions() {
        return [
            { label: 'All', value: 'All' },
            { label: 'Not Started', value: 'Not Started' },
            { label: 'In Progress', value: 'In Progress' },
            { label: 'Completed', value: 'Completed' },
            { label: 'On Hold', value: 'On Hold' }
        ];
    }

    @wire(getSummaryData)
    wiredSummary(result) {
        this.wiredSummaryResult = result;
        const { data, error } = result;
        if (data) this.summary = data;
        else if (error) console.error('Summary error', error);
    }

    @wire(getEmployeeData, { searchKey: '$searchKey', filterStatus: '$filterStatus' })
    wiredEmployees(result) {
        this.wiredEmployeesResult = result;
        const { data, error } = result;
        if (data) {
            this.employees = data.map(emp => {
                const tasks = (emp.tasks || []).map(t => {
                    return {
                        ...t,
                        dueDate: t.dueDate ? new Date(t.dueDate).toLocaleDateString() : '',
                        badgeClass: this._taskBadgeClass(t.status)
                    };
                });

                return {
                    ...emp,
                    isExpanded: false,
                    isChecking: false,
                    tasks,
                    onboardingClass: this._getBadgeClass(emp.onboardingStatus),
                    backgroundClass: this._getBadgeClass(emp.backgroundStatus),
                    iconName: 'utility:chevronright',
                };
            });
        } else if (error) {
            console.error('Employees error', error);
            this.employees = [];
        }
    }

    handleSearch(event) {
        this.searchKey = event.target.value;
    }

    handleFilter(event) {
        this.filterStatus = event.detail.value;
    }

    toggleExpand(event) {
        const empId = event.currentTarget.dataset.id;
        if (!empId) return;
        this.employees = this.employees.map(emp => {
            if (emp.id === empId) {
                const expanded = !emp.isExpanded;
                return { ...emp, isExpanded: expanded, iconName: expanded ? 'utility:chevrondown' : 'utility:chevronright' };
            }
            return emp;
        });
    }

    async handleRunBackgroundCheck(event) {
        const empId = event.currentTarget.dataset.id;
        if (!empId) return;
        this._setCheckingFlag(empId, true);
        try {
            await runBackgroundCheck({ employeeId: empId });
            this.dispatchEvent(new ShowToastEvent({
                title: 'Background check started',
                message: 'The background check job has been queued. Results will appear after the job completes.',
                variant: 'success'
            }));
            if (this.wiredEmployeesResult) await refreshApex(this.wiredEmployeesResult);
            if (this.wiredSummaryResult) await refreshApex(this.wiredSummaryResult);
        } catch (err) {
            console.error('runBackgroundCheck error', err);
            this.dispatchEvent(new ShowToastEvent({
                title: 'Error',
                message: (err && err.body && err.body.message) ? err.body.message : 'Could not start background check',
                variant: 'error'
            }));
        } finally {
            this._setCheckingFlag(empId, false);
        }
    }

    _setCheckingFlag(empId, flag) {
        this.employees = this.employees.map(emp => (emp.id === empId ? { ...emp, isChecking: flag } : emp));
    }

    _getBadgeClass(status) {
        switch (status) {
            case 'Completed':
            case 'Clear':
                return 'badge success';
            case 'In Progress':
            case 'Pending':
                return 'badge warning';
            case 'Flagged':
            case 'On Hold':
                return 'badge danger';
            default:
                return 'badge neutral';
        }
    }

    _taskBadgeClass(status) {
        switch (status) {
            case 'Completed':
                return 'task-badge-completed';
            case 'In Progress':
                return 'task-badge-inprogress';
            case 'Not Started':
                return 'task-badge-notstarted';
            default:
                return 'task-badge-neutral';
        }
    }

    // ----------------------------
    // Create Employee Modal handlers
    // ----------------------------
    openCreateModal() {
        this.showCreateModal = true;
        // reset fields
        this.newEmployee = {
            name: '',
            employeeNumber: '',
            email: '',
            phone: '',
            jobTitle: '',
            managerId: '',
            startDate: ''
        };
    }

    closeCreateModal() {
        this.showCreateModal = false;
    }

    handleCreateChange(event) {
        const field = event.target.dataset.field;
        if (!field) return;
        this.newEmployee = { ...this.newEmployee, [field]: event.target.value };
    }

    async createEmployee() {
        // basic validation
        if (!this.newEmployee.name || this.newEmployee.name.trim() === '') {
            this.dispatchEvent(new ShowToastEvent({
                title: 'Validation Error',
                message: 'Full Name is required.',
                variant: 'error'
            }));
            return;
        }

        // prepare params
        const params = {
            name: this.newEmployee.name,
            employeeNumber: this.newEmployee.employeeNumber || null,
            email: this.newEmployee.email || null,
            phone: this.newEmployee.phone || null,
            jobTitle: this.newEmployee.jobTitle || null,
            managerId: this.newEmployee.managerId || null,
            startDate: this.newEmployee.startDate || null
        };

        try {
            const res = await createEmployeeApex(params);
            if (res && res.success) {
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Employee Created',
                    message: `Created ${res.name}`,
                    variant: 'success'
                }));

                // close modal and refresh data
                this.closeCreateModal();
                if (this.wiredEmployeesResult) await refreshApex(this.wiredEmployeesResult);
                if (this.wiredSummaryResult) await refreshApex(this.wiredSummaryResult);
            } else {
                this.dispatchEvent(new ShowToastEvent({
                    title: 'Error Creating Employee',
                    message: res && res.errorMessage ? res.errorMessage : 'Unknown error',
                    variant: 'error'
                }));
            }
        } catch (err) {
            console.error('createEmployee error', err);
            this.dispatchEvent(new ShowToastEvent({
                title: 'Error',
                message: (err && err.body && err.body.message) ? err.body.message : 'Could not create employee',
                variant: 'error'
            }));
        }
    }
}